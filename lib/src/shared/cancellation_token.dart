import 'dart:async';
import 'exceptions.dart';

/// A token that can be used to cancel asynchronous operations.
///
/// This class provides a mechanism to signal cancellation to long-running
/// operations and allows them to terminate gracefully.
///
/// Example usage:
/// ```dart
/// final token = CancellationToken();
///
/// Future<void> longRunningOperation(CancellationToken token) async {
///   for (int i = 0; i < 100; i++) {
///     if (token.isCancelled) {
///       throw CancelledException('Operation cancelled at step $i');
///     }
///     await Future.delayed(Duration(milliseconds: 100));
///   }
/// }
///
/// // Start the operation
/// final operation = longRunningOperation(token);
///
/// // Cancel after 2 seconds
/// Future.delayed(Duration(seconds: 2), () => token.cancel());
///
/// try {
///   await operation;
/// } on CancelledException catch (e) {
///   print('Cancelled: $e');
/// }
/// ```
class CancellationToken {
  bool _isCancelled = false;
  final Completer<void> _completer = Completer<void>();

  /// Whether this token has been cancelled.
  bool get isCancelled => _isCancelled;

  /// A future that completes when this token is cancelled.
  ///
  /// This can be used with [Future.any] to race operations against cancellation:
  /// ```dart
  /// await Future.any([
  ///   someOperation(),
  ///   token.whenCancelled.then((_) => throw CancelledException()),
  /// ]);
  /// ```
  Future<void> get whenCancelled => _completer.future;

  /// Cancels this token.
  ///
  /// Once called, [isCancelled] will return true and [whenCancelled] will complete.
  /// Subsequent calls to [cancel] have no effect.
  void cancel() {
    if (!_isCancelled) {
      _isCancelled = true;
      if (!_completer.isCompleted) {
        _completer.complete();
      }
    }
  }

  /// Throws a [CancelledException] if this token has been cancelled.
  ///
  /// This is a convenience method for checking cancellation and throwing
  /// in a single call.
  ///
  /// Example:
  /// ```dart
  /// Future<void> operation(CancellationToken token) async {
  ///   token.throwIfCancelled();  // Throws if already cancelled
  ///   await step1();
  ///   token.throwIfCancelled();  // Check before next step
  ///   await step2();
  /// }
  /// ```
  void throwIfCancelled([String? message]) {
    if (_isCancelled) {
      throw CancelledException(
          message ?? 'Operation was cancelled by cancellation token');
    }
  }
}
