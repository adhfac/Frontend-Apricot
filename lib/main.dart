import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:http/http.dart' as http;

// Sesuaikan URL backend:
// - Android Emulator  : "http://10.0.2.2:8000"
// - HP Fisik (1 WiFi) : "http://192.168.x.x:8000" (cek lewat ipconfig di laptop)
// - Cloudflare Tunnel : "https://xxxx.trycloudflare.com"
const String baseUrl = "http://localhost:8000";

void main() {
  runApp(const ApricotApp());
}

class ApricotApp extends StatelessWidget {
  const ApricotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Apricot',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0D47A1),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: const ChatScreen(),
    );
  }
}

class SourceCitation {
  final String modul;
  final String halaman;

  SourceCitation({required this.modul, required this.halaman});

  factory SourceCitation.fromJson(Map<String, dynamic> json) {
    return SourceCitation(
      modul: json['modul'] ?? 'Buku Panduan Coretax',
      halaman: json['halaman'] ?? '-',
    );
  }
}

class ChatMessage {
  final bool isUser;
  String text;
  List<SourceCitation> sources;
  bool isStreaming;

  ChatMessage({
    required this.isUser,
    required this.text,
    this.sources = const [],
    this.isStreaming = false,
  });
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<ChatMessage> _messages = [];

  bool _isGenerating = false;

  List<String> _suggestedPrompts = [
    "Bagaimana cara aktivasi akun Wajib Pajak di Coretax?",
    "Langkah-langkah pelaporan SPT Tahunan PPh Orang Pribadi",
    "Cara membuat Faktur Pajak Keluaran di modul e-Faktur",
    "Bagaimana cara membuat kode billing dan melakukan pembayaran pajak?",
  ];

  @override
  void initState() {
    super.initState();
    _fetchSuggestedPrompts();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _fetchSuggestedPrompts() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl/api/prompts'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final List<dynamic> prompts = data['prompts'] ?? [];
        if (prompts.isNotEmpty && mounted) {
          setState(() {
            _suggestedPrompts = prompts.cast<String>();
          });
        }
      }
    } catch (_) {
      // Gunakan daftar fallback default jika server belum terjangkau
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _sendMessage([String? presetQuestion]) async {
    final question = (presetQuestion ?? _controller.text).trim();
    if (question.isEmpty || _isGenerating) return;

    _controller.clear();
    FocusScope.of(context).unfocus();

    final botMessage = ChatMessage(isUser: false, text: '', isStreaming: true);

    setState(() {
      _messages.add(ChatMessage(isUser: true, text: question));
      _messages.add(botMessage);
      _isGenerating = true;
    });
    _scrollToBottom();

    final client = http.Client();
    try {
      final request =
          http.Request('POST', Uri.parse('$baseUrl/api/chat/stream'))
            ..headers['Content-Type'] = 'application/json'
            ..headers['Accept'] = 'text/event-stream'
            ..body = jsonEncode({'question': question, 'top_k': 5});

      final streamedResponse = await client.send(request);

      if (streamedResponse.statusCode != 200) {
        throw Exception(
          'Server mengembalikan status ${streamedResponse.statusCode}',
        );
      }

      final lineStream = streamedResponse.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter());

      await for (final line in lineStream) {
        if (!line.startsWith('data: ')) continue;
        final rawJson = line.substring(6).trim();
        if (rawJson.isEmpty) continue;

        final event = jsonDecode(rawJson) as Map<String, dynamic>;
        final type = event['type'];

        if (!mounted) break;

        if (type == 'sources') {
          final items = (event['items'] as List<dynamic>? ?? [])
              .map((e) => SourceCitation.fromJson(e as Map<String, dynamic>))
              .toList();
          setState(() {
            botMessage.sources = items;
          });
        } else if (type == 'token') {
          final content = event['content'] as String? ?? '';
          setState(() {
            botMessage.text += content;
          });
          _scrollToBottom();
        } else if (type == 'error') {
          setState(() {
            botMessage.text = 'Terjadi kesalahan server: ${event['message']}';
            botMessage.isStreaming = false;
          });
        } else if (type == 'done') {
          setState(() {
            botMessage.isStreaming = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (botMessage.text.isEmpty) {
            botMessage.text =
                'Gagal terhubung ke server backend.\nPastikan FastAPI aktif dan alamat `baseUrl` sudah benar.\n\nDetail: $e';
          }
          botMessage.isStreaming = false;
        });
      }
    } finally {
      client.close();
      if (mounted) {
        setState(() {
          botMessage.isStreaming = false;
          _isGenerating = false;
        });
        _scrollToBottom();
      }
    }
  }

  void _clearChat() {
    if (_isGenerating) return;
    setState(() {
      _messages.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Apricot',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            Text(
              'Asisten Panduan Coretax DJP',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400),
            ),
          ],
        ),
        actions: [
          if (_messages.isNotEmpty)
            IconButton(
              tooltip: 'Percakapan Baru',
              onPressed: _isGenerating ? null : _clearChat,
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty
                ? _buildEmptyState(colorScheme)
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 16,
                    ),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) {
                      return _buildMessageBubble(_messages[index], colorScheme);
                    },
                  ),
          ),
          _buildInputBar(colorScheme),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ColorScheme colorScheme) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.account_balance_rounded,
                size: 40,
                color: colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Tanya Seputar Coretax DJP',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Jawaban disusun langsung berdasarkan Buku Panduan Resmi Coretax DJP lengkap dengan rujukan modul dan halaman.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade700, fontSize: 13.5),
            ),
            const SizedBox(height: 24),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Pertanyaan Pemantik:',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade700,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _suggestedPrompts.map((prompt) {
                return ActionChip(
                  avatar: Icon(
                    Icons.bolt_rounded,
                    size: 16,
                    color: colorScheme.primary,
                  ),
                  label: Text(prompt, style: const TextStyle(fontSize: 13)),
                  backgroundColor: colorScheme.surfaceContainerLow,
                  side: BorderSide(color: colorScheme.outlineVariant),
                  onPressed: () => _sendMessage(prompt),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage message, ColorScheme colorScheme) {
    if (message.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 14, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colorScheme.primary,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(16),
              topRight: Radius.circular(16),
              bottomLeft: Radius.circular(16),
              bottomRight: Radius.circular(4),
            ),
          ),
          child: Text(
            message.text,
            style: TextStyle(color: colorScheme.onPrimary, fontSize: 14.5),
          ),
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16, right: 24),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(4),
            bottomRight: Radius.circular(16),
          ),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message.text.isEmpty && message.isStreaming)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Mencari panduan Coretax...',
                    style: TextStyle(
                      fontSize: 13,
                      fontStyle: FontStyle.italic,
                      color: Colors.grey.shade700,
                    ),
                  ),
                ],
              )
            else
              MarkdownBody(
                data: message.text + (message.isStreaming ? ' ▍' : ''),
                selectable: true,
                styleSheet: MarkdownStyleSheet(
                  p: const TextStyle(fontSize: 14.5, height: 1.45),
                  listBullet: const TextStyle(fontSize: 14.5),
                ),
              ),
            if (!message.isStreaming && message.sources.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 8),
              Text(
                'Sumber Referensi:',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade700,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: message.sources.map((src) {
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.menu_book_rounded,
                          size: 13,
                          color: colorScheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            '${src.modul} • ${src.halaman}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: colorScheme.onSecondaryContainer,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInputBar(ColorScheme colorScheme) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendMessage(),
                enabled: !_isGenerating,
                decoration: InputDecoration(
                  hintText: 'Tulis pertanyaan seputar Coretax...',
                  hintStyle: const TextStyle(fontSize: 14),
                  filled: true,
                  fillColor: colorScheme.surfaceContainerLow,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _isGenerating ? null : () => _sendMessage(),
              style: FilledButton.styleFrom(
                shape: const CircleBorder(),
                padding: const EdgeInsets.all(13),
              ),
              child: const Icon(Icons.send_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
