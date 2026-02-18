import 'package:flutter_test/flutter_test.dart';
import 'package:vapi/src/shared/retry_utils.dart';

void main() {
  group('RetryConfig', () {
    test('has correct default values', () {
      const config = RetryConfig();
      expect(config.maxRetries, 3);
      expect(config.initialDelay, const Duration(milliseconds: 500));
      expect(config.backoffMultiplier, 2.0);
      expect(config.maxDelay, const Duration(seconds: 10));
      expect(config.retryIf, null);
    });

    test('api preset has correct values', () {
      const config = RetryConfig.api;
      expect(config.maxRetries, 3);
      expect(config.initialDelay, const Duration(milliseconds: 500));
      expect(config.backoffMultiplier, 2.0);
      expect(config.maxDelay, const Duration(seconds: 10));
    });

    test('aggressive preset has correct values', () {
      const config = RetryConfig.aggressive;
      expect(config.maxRetries, 5);
      expect(config.initialDelay, const Duration(seconds: 1));
      expect(config.backoffMultiplier, 2.0);
      expect(config.maxDelay, const Duration(seconds: 30));
    });

    test('quick preset has correct values', () {
      const config = RetryConfig.quick;
      expect(config.maxRetries, 2);
      expect(config.initialDelay, const Duration(milliseconds: 200));
      expect(config.backoffMultiplier, 1.5);
      expect(config.maxDelay, const Duration(seconds: 1));
    });
  });

  group('retryWithBackoff', () {
    test('succeeds on first attempt', () async {
      int attempts = 0;
      final result = await retryWithBackoff(
        () async {
          attempts++;
          return 'success';
        },
        config: const RetryConfig(maxRetries: 3),
      );

      expect(result, 'success');
      expect(attempts, 1);
    });

    test('retries and eventually succeeds', () async {
      int attempts = 0;
      final result = await retryWithBackoff(
        () async {
          attempts++;
          if (attempts < 3) {
            throw Exception('Temporary failure');
          }
          return 'success';
        },
        config: const RetryConfig(
          maxRetries: 3,
          initialDelay: Duration(milliseconds: 10),
        ),
      );

      expect(result, 'success');
      expect(attempts, 3);
    });

    test('throws after max retries', () async {
      int attempts = 0;
      
      try {
        await retryWithBackoff(
          () async {
            attempts++;
            throw Exception('Persistent failure');
          },
          config: const RetryConfig(
            maxRetries: 3,
            initialDelay: Duration(milliseconds: 10),
          ),
        );
        fail('Should have thrown an exception');
      } catch (e) {
        expect(e, isA<Exception>());
        expect(attempts, 4); // Initial attempt + 3 retries
      }
    });

    test('respects retryIf predicate - retries matching errors', () async {
      int attempts = 0;
      final result = await retryWithBackoff(
        () async {
          attempts++;
          if (attempts < 3) {
            throw const FormatException('Retryable error');
          }
          return 'success';
        },
        config: RetryConfig(
          maxRetries: 3,
          initialDelay: const Duration(milliseconds: 10),
          retryIf: (error) => error is FormatException,
        ),
      );

      expect(result, 'success');
      expect(attempts, 3);
    });

    test('respects retryIf predicate - does not retry non-matching errors',
        () async {
      int attempts = 0;
      
      try {
        await retryWithBackoff(
          () async {
            attempts++;
            throw StateError('Non-retryable error');
          },
          config: RetryConfig(
            maxRetries: 3,
            initialDelay: const Duration(milliseconds: 10),
            retryIf: (error) => error is FormatException,
          ),
        );
        fail('Should have thrown a StateError');
      } catch (e) {
        expect(e, isA<StateError>());
        expect(attempts, 1); // Only initial attempt, no retries
      }
    });

    test('calls onRetry callback with correct attempt number', () async {
      final retryAttempts = <int>[];
      final retryErrors = <dynamic>[];

      try {
        await retryWithBackoff(
          () async {
            throw Exception('Test error');
          },
          config: const RetryConfig(
            maxRetries: 3,
            initialDelay: Duration(milliseconds: 10),
          ),
          onRetry: (attempt, error) {
            retryAttempts.add(attempt);
            retryErrors.add(error);
          },
        );
      } catch (e) {
        // Expected to fail
      }

      expect(retryAttempts, [1, 2, 3]);
      expect(retryErrors.length, 3);
      expect(retryErrors.every((e) => e is Exception), true);
    });

    test('applies exponential backoff correctly', () async {
      int attempts = 0;
      final delays = <Duration>[];
      final stopwatch = Stopwatch()..start();

      try {
        await retryWithBackoff(
          () async {
            attempts++;
            if (attempts > 1) {
              delays.add(Duration(milliseconds: stopwatch.elapsedMilliseconds));
              stopwatch.reset();
            }
            throw Exception('Test error');
          },
          config: const RetryConfig(
            maxRetries: 3,
            initialDelay: Duration(milliseconds: 100),
            backoffMultiplier: 2.0,
          ),
        );
      } catch (e) {
        // Expected to fail
      }

      expect(attempts, 4); // Initial + 3 retries

      // Check that delays increase (with some tolerance for timing)
      expect(delays[0].inMilliseconds, greaterThanOrEqualTo(90)); // ~100ms
      expect(delays[1].inMilliseconds, greaterThanOrEqualTo(180)); // ~200ms
      expect(delays[2].inMilliseconds, greaterThanOrEqualTo(360)); // ~400ms
    });

    test('respects maxDelay', () async {
      int attempts = 0;
      final delays = <Duration>[];
      final stopwatch = Stopwatch()..start();

      try {
        await retryWithBackoff(
          () async {
            attempts++;
            if (attempts > 1) {
              delays.add(Duration(milliseconds: stopwatch.elapsedMilliseconds));
              stopwatch.reset();
            }
            throw Exception('Test error');
          },
          config: const RetryConfig(
            maxRetries: 5,
            initialDelay: Duration(milliseconds: 100),
            backoffMultiplier: 3.0,
            maxDelay: Duration(milliseconds: 300),
          ),
        );
      } catch (e) {
        // Expected to fail
      }

      // All delays should be capped at maxDelay
      for (final delay in delays) {
        expect(delay.inMilliseconds, lessThanOrEqualTo(350)); // 300ms + tolerance
      }
    });

    test('works with async operations that take time', () async {
      int attempts = 0;
      final result = await retryWithBackoff(
        () async {
          attempts++;
          await Future.delayed(const Duration(milliseconds: 50));
          if (attempts < 2) {
            throw Exception('Temporary failure');
          }
          return 'success';
        },
        config: const RetryConfig(
          maxRetries: 3,
          initialDelay: Duration(milliseconds: 10),
        ),
      );

      expect(result, 'success');
      expect(attempts, 2);
    });
  });
}
