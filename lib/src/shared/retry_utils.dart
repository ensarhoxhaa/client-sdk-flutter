import 'dart:async';

/// Configuration for retry behavior.
///
/// This class defines how operations should be retried when they fail,
/// including the number of attempts, delay between attempts, and which
/// errors should trigger a retry.
class RetryConfig {
  /// Maximum number of retry attempts.
  ///
  /// The operation will be attempted up to [maxRetries] times.
  /// A value of 0 means no retries (only the initial attempt).
  final int maxRetries;

  /// Initial delay before the first retry.
  ///
  /// Subsequent delays are calculated using exponential backoff
  /// with the [backoffMultiplier].
  final Duration initialDelay;

  /// Multiplier for exponential backoff.
  ///
  /// Each retry delay is calculated as: delay * backoffMultiplier
  /// For example, with initialDelay=500ms and backoffMultiplier=2.0:
  /// - Retry 1: 500ms
  /// - Retry 2: 1000ms
  /// - Retry 3: 2000ms
  /// - Retry 4: 4000ms
  final double backoffMultiplier;

  /// Maximum delay between retry attempts.
  ///
  /// Even with exponential backoff, the delay will not exceed [maxDelay].
  final Duration maxDelay;

  /// Optional predicate to determine if an error should trigger a retry.
  ///
  /// If provided, only errors for which this function returns true will
  /// be retried. If null, all errors trigger retries.
  ///
  /// Example:
  /// ```dart
  /// retryIf: (error) => error is SocketException || error is TimeoutException
  /// ```
  final bool Function(dynamic error)? retryIf;

  /// Creates a retry configuration.
  const RetryConfig({
    this.maxRetries = 3,
    this.initialDelay = const Duration(milliseconds: 500),
    this.backoffMultiplier = 2.0,
    this.maxDelay = const Duration(seconds: 10),
    this.retryIf,
  });

  /// Default retry configuration for API calls.
  ///
  /// Uses 3 retries with 500ms initial delay and exponential backoff.
  static const api = RetryConfig(
    maxRetries: 3,
    initialDelay: Duration(milliseconds: 500),
    backoffMultiplier: 2.0,
    maxDelay: Duration(seconds: 10),
  );

  /// Aggressive retry configuration for critical operations.
  ///
  /// Uses 5 retries with longer delays.
  static const aggressive = RetryConfig(
    maxRetries: 5,
    initialDelay: Duration(seconds: 1),
    backoffMultiplier: 2.0,
    maxDelay: Duration(seconds: 30),
  );

  /// Quick retry configuration for fast-failing operations.
  ///
  /// Uses 2 retries with minimal delay.
  static const quick = RetryConfig(
    maxRetries: 2,
    initialDelay: Duration(milliseconds: 200),
    backoffMultiplier: 1.5,
    maxDelay: Duration(seconds: 1),
  );
}

/// Executes an operation with retry logic and exponential backoff.
///
/// The [operation] will be attempted up to [config.maxRetries] times,
/// with exponential backoff between attempts. If [onRetry] is provided,
/// it will be called before each retry attempt with the attempt number.
///
/// Example:
/// ```dart
/// final result = await retryWithBackoff(
///   () async => await apiCall(),
///   config: RetryConfig.api,
///   onRetry: (attempt) => print('Retrying... attempt $attempt'),
/// );
/// ```
///
/// Throws the last error encountered if all retry attempts fail.
Future<T> retryWithBackoff<T>(
  Future<T> Function() operation, {
  RetryConfig config = const RetryConfig(),
  void Function(int attempt, dynamic error)? onRetry,
}) async {
  int attempt = 0;
  Duration delay = config.initialDelay;

  while (true) {
    attempt++;

    try {
      return await operation();
    } catch (error) {
      // Check if we should retry this error
      if (config.retryIf != null && !config.retryIf!(error)) {
        rethrow;
      }

      // Check if we've exhausted all attempts (initial + retries)
      if (attempt > config.maxRetries) {
        rethrow;
      }

      // Notify about retry attempt
      if (onRetry != null) {
        onRetry(attempt, error);
      }

      // Wait before retrying
      await Future.delayed(delay);

      // Calculate next delay with exponential backoff
      delay = Duration(
        milliseconds: (delay.inMilliseconds * config.backoffMultiplier).round(),
      );
      if (delay > config.maxDelay) {
        delay = config.maxDelay;
      }
    }
  }
}
