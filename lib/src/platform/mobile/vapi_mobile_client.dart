import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:daily_flutter/daily_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../vapi_client_interface.dart';
import '../../vapi_call_interface.dart';
import '../../shared/exceptions.dart';
import '../../shared/assistant_config.dart';
import '../../shared/retry_utils.dart';
import '../../shared/cancellation_token.dart';
import 'vapi_mobile_call.dart';

/// Mobile-specific implementation of the Vapi client.
///
/// This implementation uses the Daily.co WebRTC SDK for real-time communication
/// and handles mobile-specific concerns like permissions and audio device management.
///
/// Features:
/// - Automatic microphone permission handling
/// - WebRTC-based real-time communication
/// - Mobile audio device management
/// - Retry logic for network failures
class VapiMobileClient implements VapiClientInterface {
  @override
  final String publicKey;

  @override
  final String apiBaseUrl;

  /// Creates a new mobile Vapi client.
  ///
  /// [publicKey] is required for API authentication.
  /// [apiBaseUrl] defaults to the production Vapi API.
  VapiMobileClient({
    required this.publicKey,
    this.apiBaseUrl = defaultApiBaseUrl,
  }) {
    if (publicKey.isEmpty) {
      throw const VapiConfigurationException('Public key cannot be empty');
    }
  }

  @override
  Future<VapiCall> start({
    String? assistantId,
    Map<String, dynamic>? assistant,
    Map<String, dynamic> assistantOverrides = const {},
    Duration clientCreationTimeoutDuration = const Duration(seconds: 10),
    bool waitUntilActive = false,
    CancellationToken? cancellationToken,
  }) async {
    if (assistantId == null && assistant == null) {
      throw const VapiMissingAssistantException();
    }

    // Check for cancellation before starting
    cancellationToken?.throwIfCancelled('Call start cancelled before beginning');

    final apiResponse = await _createVapiCall(
      assistantId: assistantId,
      assistant: assistant,
      assistantOverrides: assistantOverrides,
      cancellationToken: cancellationToken,
    );

    // Check for cancellation after API call
    cancellationToken?.throwIfCancelled('Call start cancelled after API call');

    final client = await _createClientWithRetries(
      clientCreationTimeoutDuration,
      cancellationToken: cancellationToken,
    );

    // Check for cancellation after client creation
    if (cancellationToken?.isCancelled ?? false) {
      client.dispose();
      throw const CancelledException('Call start cancelled after client creation');
    }

    try {
      return await VapiMobileCall.create(
        client,
        apiResponse,
        waitUntilActive: waitUntilActive,
        cancellationToken: cancellationToken,
      );
    } catch (e) {
      client.dispose();
      rethrow;
    }
  }

  @override
  void dispose() {
    // Mobile client doesn't hold persistent resources
    // Individual calls manage their own cleanup
  }

  /// Requests microphone permission from the user.
  ///
  /// On mobile platforms, microphone access requires explicit user permission.
  /// This method handles the permission request flow and guides users to
  /// app settings if permission is permanently denied.
  Future<void> _requestMicrophonePermission() async {
    var microphoneStatus = await Permission.microphone.request();

    if (microphoneStatus.isDenied) {
      microphoneStatus = await Permission.microphone.request();

      if (microphoneStatus.isPermanentlyDenied) {
        await openAppSettings();
        return;
      }
    }
  }

  /// Creates a call on Vapi servers and returns the full API response.
  ///
  /// This method handles the HTTP request to create a new call session
  /// and validates the response before returning.
  ///
  /// The request includes retry logic with exponential backoff to handle
  /// transient network failures. Only network errors and 5xx server errors
  /// are retried; 4xx client errors (authentication, validation) fail immediately.
  ///
  /// [cancellationToken] can be used to cancel the operation at any point.
  Future<Map<String, dynamic>> _createVapiCall({
    String? assistantId,
    Map<String, dynamic>? assistant,
    Map<String, dynamic> assistantOverrides = const {},
    CancellationToken? cancellationToken,
  }) async {
    return await retryWithBackoff(
      () async {
        // Check for cancellation before each attempt
        cancellationToken?.throwIfCancelled('Call creation cancelled');

        final url = Uri.parse('$apiBaseUrl/call/web');
        final headers = {
          'Authorization': 'Bearer $publicKey',
          'Content-Type': 'application/json',
        };

        final assistantConfig = AssistantConfig(
            assistantId: assistantId,
            assistant: assistant,
            assistantOverrides: assistantOverrides);

        final response = await http.post(
          url,
          headers: headers,
          body: jsonEncode(assistantConfig.createRequestBody()),
        );

        if (response.statusCode != 201) {
          final exception = VapiStartCallException(
              'Failed to create call (${response.statusCode}): ${response.body}');

          // Don't retry client errors (4xx) - these indicate invalid requests
          // that won't succeed on retry (bad auth, validation errors, etc.)
          if (response.statusCode >= 400 && response.statusCode < 500) {
            throw exception;
          }

          // Retry server errors (5xx) - these might be transient
          throw exception;
        }

        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (data['webCallUrl'] == null) {
          throw const VapiStartCallException('Call URL not found in response');
        }

        return data;
      },
      config: RetryConfig(
        maxRetries: 3,
        initialDelay: const Duration(milliseconds: 500),
        backoffMultiplier: 2.0,
        maxDelay: const Duration(seconds: 10),
        retryIf: (error) {
          // Don't retry if cancelled
          if (error is CancelledException) {
            return false;
          }

          // Retry on network/connection errors
          if (error is SocketException ||
              error is TimeoutException ||
              error is http.ClientException) {
            return true;
          }

          // Retry on VapiStartCallException only if it's a server error (5xx)
          // Client errors (4xx) are already excluded in the operation above
          if (error is VapiStartCallException) {
            final errorMsg = error.details?.toString() ?? error.message;
            // If status code is in error message and it's 5xx, retry
            if (errorMsg.contains('(5')) {
              return true;
            }
          }

          return false;
        },
      ),
      onRetry: (attempt, error) {
        // Check for cancellation before retrying
        cancellationToken?.throwIfCancelled('Call creation cancelled before retry');
        
        // Log retry attempts for debugging
        // You can add your logging mechanism here
        // print('Retrying API call... attempt $attempt of 3. Error: $error');
      },
    );
  }

  /// Creates a Daily CallClient with retry logic.
  ///
  /// Network conditions and device states can cause client creation to fail.
  /// This method implements exponential backoff retry logic to handle
  /// transient failures gracefully.
  ///
  /// [cancellationToken] can be used to cancel the operation at any point.
  Future<CallClient> _createClientWithRetries(
    Duration clientCreationTimeoutDuration, {
    CancellationToken? cancellationToken,
  }) async {
    const maxRetries = 5;

    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        // Check for cancellation before each attempt
        cancellationToken?.throwIfCancelled('Client creation cancelled');

        final client =
            await _createClientWithTimeout(clientCreationTimeoutDuration);
        return client;
      } catch (error) {
        // Don't retry if cancelled
        if (error is CancelledException) {
          rethrow;
        }

        if (attempt >= maxRetries) {
          rethrow;
        }
      }
    }

    // This should never be reached due to the rethrow above, but added for completeness
    throw const VapiStartCallException();
  }

  /// Creates a CallClient with a timeout.
  ///
  /// Client creation can hang in poor network conditions.
  /// This method ensures creation fails fast if it takes too long.
  Future<CallClient> _createClientWithTimeout(Duration timeout) async {
    try {
      return await CallClient.create().timeout(
        timeout,
        onTimeout: () {
          throw const VapiStartCallException();
        },
      );
    } catch (error) {
      if (error is VapiStartCallException) {
        rethrow;
      }
      throw VapiStartCallException(error);
    }
  }
}

/// Common interface for retrieving the implementation
/// so conditional imports can be used.
///
/// [publicKey] is required for API authentication.
/// [apiBaseUrl] defaults to the production Vapi API.
getImplementation({
  required String publicKey,
  String apiBaseUrl = defaultApiBaseUrl,
}) {
  return VapiMobileClient(publicKey: publicKey, apiBaseUrl: apiBaseUrl);
}

/// Returns a completer that is already completed
Completer<void> getPlatformInitialized() {
  return Completer<void>()..complete();
}
