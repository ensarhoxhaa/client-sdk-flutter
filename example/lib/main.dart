import 'package:flutter/material.dart';
import 'package:vapi/vapi.dart';

void main() async {
  // Wait for the Vapi SDK to be ready (required for web, instant on mobile)
  await VapiClient.platformInitialized.future;
  runApp(const MaterialApp(home: MyApp()));
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  String buttonText = 'Start Call';
  bool isLoading = false;
  bool isCallStarted = false;
  CancellationToken? _cancellationToken;

  VapiClient? vapiClient;
  VapiCall? currentCall;

  // Controllers for text fields
  final TextEditingController _publicKeyController = TextEditingController();
  final TextEditingController _assistantIdController = TextEditingController();

  @override
  void initState() {
    super.initState();
  }

  void _handleCallEvents(VapiEvent event) {
    if (event.label == "call-start") {
      setState(() {
        buttonText = 'End Call';
        isLoading = false;
        isCallStarted = true;
      });
      debugPrint('call started');
    }
    if (event.label == "call-end") {
      setState(() {
        buttonText = 'Start Call';
        isLoading = false;
        isCallStarted = false;
        currentCall = null;
      });
      debugPrint('call ended');
    }
    if (event.label == "message") {
      debugPrint('Message: ${event.value}');
    }
  }

  Future<void> _onButtonPressed() async {
    // If loading, cancel the operation
    if (isLoading) {
      _cancelCallStart();
      return;
    }

    setState(() {
      buttonText = 'Cancel';
      isLoading = true;
      _cancellationToken = CancellationToken();
    });

    try {
      // Initialize client if not already done
      // The factory automatically selects the appropriate platform implementation
      vapiClient ??= VapiClient(_publicKeyController.text.trim());

      if (!isCallStarted) {
        // Start a new call using assistant ID with cancellation support
        final call = await vapiClient!.start(
          assistantId: _assistantIdController.text.trim(),
          cancellationToken: _cancellationToken,
        );

        currentCall = call;
        call.onEvent.listen(_handleCallEvents);
      } else {
        // End the current call
        await currentCall?.stop();
      }
    } on CancelledException catch (e) {
      // Handle cancellation gracefully
      debugPrint('Call start cancelled: $e');
      if (mounted) {
        setState(() {
          buttonText = 'Start Call';
          isLoading = false;
        });
        
        // Show cancellation message
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Call start cancelled'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      debugPrint('Error: $e');
      setState(() {
        buttonText = 'Start Call';
        isLoading = false;
      });

      // Show error dialog
      if (mounted) {
        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Error'),
            content: Text('Failed to start call: $e'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } finally {
      _cancellationToken = null;
    }
  }

  void _cancelCallStart() {
    debugPrint('Cancelling call start...');
    _cancellationToken?.cancel();
    setState(() {
      buttonText = 'Start Call';
      isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const SelectableText('Vapi Test App'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SelectableText(
              'Vapi Flutter SDK Demo',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _publicKeyController,
              decoration: const InputDecoration(
                labelText: 'VAPI Public Key',
                border: OutlineInputBorder(),
                hintText: 'Enter your VAPI public key',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _assistantIdController,
              decoration: const InputDecoration(
                labelText: 'VAPI Assistant ID',
                border: OutlineInputBorder(),
                hintText: 'Enter your VAPI assistant ID',
              ),
            ),
            const SizedBox(height: 32),
            ElevatedButton(
              onPressed: _onButtonPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor: isLoading ? Colors.red : Colors.blue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
              ),
              child: Text(buttonText),
            ),
            const SizedBox(height: 16),
            if (currentCall != null) ...[
              Text('Call Status: ${currentCall!.status}'),
              const SizedBox(height: 8),
              Text('Call ID: ${currentCall!.id}'),
              const SizedBox(height: 8),
              Text('Assistant ID: ${currentCall!.assistantId}'),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  ElevatedButton(
                    onPressed: () {
                      final isMuted = currentCall!.isMuted;
                      currentCall!.setMuted(!isMuted);
                      setState(() {}); // Refresh to update mute status
                    },
                    child: Text(currentCall!.isMuted ? 'Unmute' : 'Mute'),
                  ),
                  ElevatedButton(
                    onPressed: () async {
                      await currentCall!.send({
                        'type': 'add-message',
                        'message': {
                          'role': 'system',
                          'content': 'The user pressed a button!'
                        }
                      });
                    },
                    child: const Text('Send Message'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _publicKeyController.dispose();
    _assistantIdController.dispose();
    currentCall?.dispose();
    vapiClient?.dispose();
    super.dispose();
  }
}
