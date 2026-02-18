import 'package:flutter_test/flutter_test.dart';
import 'package:vapi/src/shared/cancellation_token.dart';
import 'package:vapi/src/shared/exceptions.dart';

void main() {
  group('CancellationToken', () {
    test('starts in non-cancelled state', () {
      final token = CancellationToken();
      expect(token.isCancelled, false);
    });

    test('becomes cancelled after cancel() is called', () {
      final token = CancellationToken();
      token.cancel();
      expect(token.isCancelled, true);
    });

    test('whenCancelled completes when cancelled', () async {
      final token = CancellationToken();
      
      // Start waiting for cancellation
      final future = token.whenCancelled;
      
      // Cancel after a short delay
      Future.delayed(const Duration(milliseconds: 50), () => token.cancel());
      
      // Should complete when cancelled
      await expectLater(future, completes);
      expect(token.isCancelled, true);
    });

    test('multiple cancel() calls are safe', () {
      final token = CancellationToken();
      token.cancel();
      token.cancel();
      token.cancel();
      expect(token.isCancelled, true);
    });

    test('throwIfCancelled does not throw when not cancelled', () {
      final token = CancellationToken();
      expect(() => token.throwIfCancelled(), returnsNormally);
    });

    test('throwIfCancelled throws when cancelled', () {
      final token = CancellationToken();
      token.cancel();
      expect(
        () => token.throwIfCancelled(),
        throwsA(isA<CancelledException>()),
      );
    });

    test('throwIfCancelled throws with custom message', () {
      final token = CancellationToken();
      token.cancel();
      
      try {
        token.throwIfCancelled('Custom cancellation message');
        fail('Should have thrown');
      } catch (e) {
        expect(e, isA<CancelledException>());
        expect(e.toString(), contains('Custom cancellation message'));
      }
    });

    test('can be used to cancel async operations', () async {
      final token = CancellationToken();
      int progress = 0;

      Future<void> longOperation() async {
        for (int i = 0; i < 10; i++) {
          token.throwIfCancelled();
          await Future.delayed(const Duration(milliseconds: 50));
          progress = i;
        }
      }

      // Start operation
      final operation = longOperation();

      // Cancel after 150ms (should complete ~3 iterations)
      Future.delayed(const Duration(milliseconds: 150), () => token.cancel());

      // Operation should throw CancelledException
      await expectLater(operation, throwsA(isA<CancelledException>()));

      // Progress should be less than 10
      expect(progress, lessThan(10));
    });

    test('whenCancelled can be used with Future.any', () async {
      final token = CancellationToken();
      
      Future<String> slowOperation() async {
        await Future.delayed(const Duration(seconds: 10));
        return 'completed';
      }

      // Race between slow operation and cancellation
      final raceFuture = Future.any([
        slowOperation(),
        token.whenCancelled.then((_) => 'cancelled'),
      ]);

      // Cancel immediately
      token.cancel();

      // Should resolve to 'cancelled'
      final result = await raceFuture;
      expect(result, 'cancelled');
    });

    test('multiple listeners to whenCancelled all complete', () async {
      final token = CancellationToken();
      
      final listener1 = token.whenCancelled;
      final listener2 = token.whenCancelled;
      final listener3 = token.whenCancelled;

      token.cancel();

      await expectLater(listener1, completes);
      await expectLater(listener2, completes);
      await expectLater(listener3, completes);
    });
  });

  group('CancelledException', () {
    test('has default message', () {
      const exception = CancelledException();
      expect(exception.message, 'Operation was cancelled');
    });

    test('accepts custom message', () {
      const exception = CancelledException('Custom message');
      expect(exception.message, 'Custom message');
    });

    test('is a VapiException', () {
      const exception = CancelledException();
      expect(exception, isA<VapiException>());
    });

    test('toString includes message', () {
      const exception = CancelledException('Test cancellation');
      expect(exception.toString(), contains('Test cancellation'));
    });
  });

  group('Cancellation Integration', () {
    test('simulates API call cancellation', () async {
      final token = CancellationToken();
      
      Future<Map<String, dynamic>> simulateApiCall() async {
        // Check before starting
        token.throwIfCancelled('API call cancelled before request');
        
        // Simulate network delay
        await Future.delayed(const Duration(milliseconds: 100));
        
        // Check after delay
        token.throwIfCancelled('API call cancelled during request');
        
        return {'status': 'success'};
      }

      // Start API call
      final apiFuture = simulateApiCall();
      
      // Cancel after 50ms (during the 100ms delay)
      Future.delayed(const Duration(milliseconds: 50), () => token.cancel());

      // Should throw CancelledException
      await expectLater(apiFuture, throwsA(isA<CancelledException>()));
    });

    test('simulates multi-step operation with cancellation', () async {
      final token = CancellationToken();
      final steps = <String>[];

      Future<void> multiStepOperation() async {
        steps.add('step1_start');
        token.throwIfCancelled();
        await Future.delayed(const Duration(milliseconds: 100));
        steps.add('step1_complete');

        steps.add('step2_start');
        token.throwIfCancelled();
        await Future.delayed(const Duration(milliseconds: 100));
        steps.add('step2_complete');

        steps.add('step3_start');
        token.throwIfCancelled();
        await Future.delayed(const Duration(milliseconds: 100));
        steps.add('step3_complete');
      }

      // Start operation
      final operation = multiStepOperation();

      // Cancel after 150ms (should be in step 2)
      Future.delayed(const Duration(milliseconds: 150), () => token.cancel());

      // Should throw
      await expectLater(operation, throwsA(isA<CancelledException>()));

      // Should have completed step 1
      expect(steps, contains('step1_start'));
      expect(steps, contains('step1_complete'));
      
      // Step 2 should be started
      expect(steps, contains('step2_start'));
    });
  });
}
