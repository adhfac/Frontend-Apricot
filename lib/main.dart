import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// Sesuaikan URL backend:
// - Android Emulator  : "http://10.0.2.2:8000"
// - HP Fisik (1 WiFi) : "http://192.168.x.x:8000" (cek lewat ipconfig di laptop)
// - Cloudflare Tunnel : "https://xxxx.trycloudflare.com"
//
// Nilai di bawah hanyalah DEFAULT. Alamat server bisa diganti kapan saja
// lewat tombol pengaturan (ikon gir) di pojok kanan atas aplikasi, dan
// pilihan terakhir akan tersimpan di perangkat.
const String defaultBaseUrl =
    "https://producer-cloth-southampton-proprietary.trycloudflare.com";
const String _prefsBaseUrlKey = 'apricot_base_url';

/// Alamat backend yang sedang aktif (bisa diubah saat aplikasi berjalan).
String baseUrl = defaultBaseUrl;

/// Merapikan input alamat server. Mengembalikan null jika tidak valid.
String? normalizeServerUrl(String raw) {
  var url = raw.trim();
  if (url.isEmpty) return null;
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    url = 'http://$url';
  }
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return null;
  return url;
}

// ─────────────────────────────────────────────────────────────
//  PALET WARNA — Vintage Modern
// ─────────────────────────────────────────────────────────────
class AppColors {
  AppColors._();

  static const Color cream = Color(0xFFF9E6A8); // latar utama
  static const Color amber = Color(0xFFF2A900); // aksen utama
  static const Color burnt = Color(0xFFCC6F00); // aksen sekunder
  static const Color ink = Color(0xFF4D2A00); // teks & struktur

  // Turunan dari palet (tint) untuk permukaan & garis
  static const Color paper = Color(0xFFFDF3D1); // krem lebih terang (kartu)
  static const Color paperDeep = Color(0xFFF3DA92); // krem lebih gelap (kode)
  static const Color line = Color(0x594D2A00); // ink 35%
  static const Color lineSoft = Color(0x264D2A00); // ink 15%
}

TextStyle _f(
  double size, {
  Color color = AppColors.ink,
  double? height,
  double? letterSpacing,
  FontStyle? fontStyle,
}) {
  // Trocchi hanya tersedia dalam satu bobot (regular),
  // hierarki dibangun lewat ukuran, warna, dan jarak.
  return GoogleFonts.trocchi(
    fontSize: size,
    color: color,
    height: height,
    letterSpacing: letterSpacing,
    fontStyle: fontStyle,
    fontWeight: FontWeight.w400,
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefsBaseUrlKey);
    if (saved != null && saved.isNotEmpty) baseUrl = saved;
  } catch (_) {
    // Jika penyimpanan gagal dibaca, pakai alamat default.
  }
  runApp(const ApricotApp());
}

class ApricotApp extends StatelessWidget {
  const ApricotApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.amber,
          brightness: Brightness.light,
        ).copyWith(
          primary: AppColors.ink,
          onPrimary: AppColors.cream,
          primaryContainer: AppColors.amber,
          onPrimaryContainer: AppColors.ink,
          secondary: AppColors.burnt,
          onSecondary: AppColors.cream,
          secondaryContainer: AppColors.paperDeep,
          onSecondaryContainer: AppColors.ink,
          tertiary: AppColors.amber,
          surface: AppColors.cream,
          onSurface: AppColors.ink,
          outline: AppColors.line,
          outlineVariant: AppColors.lineSoft,
        );

    final base = ThemeData(colorScheme: scheme, useMaterial3: true);

    return MaterialApp(
      title: 'Apricot',
      debugShowCheckedModeBanner: false,
      theme: base.copyWith(
        scaffoldBackgroundColor: AppColors.cream,
        // Memakai fontFamily dari GoogleFonts.trocchi() (bukan trocchiTextTheme)
        // agar tidak bentrok dengan tipe TextTheme dari paket material_ui.
        textTheme: base.textTheme.apply(
          fontFamily: GoogleFonts.trocchi().fontFamily,
          bodyColor: AppColors.ink,
          displayColor: AppColors.ink,
        ),
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: AppColors.burnt,
          selectionColor: AppColors.amber.withOpacity(0.35),
          selectionHandleColor: AppColors.burnt,
        ),
        progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: AppColors.burnt,
        ),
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

  Future<void> _openServerSettings() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _ServerSettingsDialog(initialUrl: baseUrl),
    );
    if (result == null || !mounted) return;

    setState(() => baseUrl = result);

    try {
      final prefs = await SharedPreferences.getInstance();
      if (result == defaultBaseUrl) {
        await prefs.remove(_prefsBaseUrlKey);
      } else {
        await prefs.setString(_prefsBaseUrlKey, result);
      }
    } catch (_) {
      // Tetap dipakai selama aplikasi berjalan walau gagal disimpan.
    }

    _fetchSuggestedPrompts();

    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          backgroundColor: AppColors.ink,
          behavior: SnackBarBehavior.floating,
          content: Text(
            'Alamat server diperbarui:\n$result',
            style: _f(13.5, color: AppColors.cream, height: 1.35),
          ),
        ),
      );
  }

  void _clearChat() {
    if (_isGenerating) return;
    setState(() {
      _messages.clear();
    });
  }

  // ───────────────────────────────────────────────────────────
  //  BUILD
  // ───────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: _buildAppBar(),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty
                ? _buildEmptyState()
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(14, 18, 14, 12),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) {
                      return _buildMessageBubble(_messages[index]);
                    },
                  ),
          ),
          _buildInputBar(),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: AppColors.ink,
      foregroundColor: AppColors.cream,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 68,
      titleSpacing: 16,
      title: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.amber,
              border: Border.all(color: AppColors.cream, width: 1.5),
            ),
            child: Container(
              margin: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.ink, width: 1),
              ),
              child: const Icon(
                Icons.account_balance_rounded,
                size: 19,
                color: AppColors.ink,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Apricot',
                style: _f(26, color: AppColors.cream, letterSpacing: 0.6),
              ),
              Text(
                'Asisten Panduan Coretax DJP',
                style: _f(12, color: AppColors.amber, letterSpacing: 0.3),
              ),
            ],
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Alamat Server',
          onPressed: _isGenerating ? null : _openServerSettings,
          icon: const Icon(Icons.settings_ethernet_rounded),
          color: AppColors.amber,
          disabledColor: AppColors.cream.withOpacity(0.35),
        ),
        if (_messages.isNotEmpty)
          IconButton(
            tooltip: 'Percakapan Baru',
            onPressed: _isGenerating ? null : _clearChat,
            icon: const Icon(Icons.refresh_rounded),
            color: AppColors.cream,
            disabledColor: AppColors.cream.withOpacity(0.35),
          ),
        const SizedBox(width: 4),
      ],
      // Garis ganda ala bingkai cetak vintage
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(6),
        child: Column(
          children: [
            SizedBox(
              height: 3,
              width: double.infinity,
              child: ColoredBox(color: AppColors.amber),
            ),
            SizedBox(height: 2),
            SizedBox(
              height: 1,
              width: double.infinity,
              child: ColoredBox(color: AppColors.burnt),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrnamentDivider() {
    return Row(
      children: [
        const Expanded(child: Divider(color: AppColors.line, height: 1)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Transform.rotate(
            angle: 0.785398, // 45°
            child: Container(width: 7, height: 7, color: AppColors.burnt),
          ),
        ),
        const Expanded(child: Divider(color: AppColors.line, height: 1)),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 28, 22, 20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Medali bergaris ganda
            Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.amber,
                border: Border.all(color: AppColors.ink, width: 2),
                boxShadow: const [
                  BoxShadow(color: AppColors.ink, offset: Offset(3, 3)),
                ],
              ),
              child: Container(
                margin: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.ink, width: 1),
                ),
                child: const Icon(
                  Icons.account_balance_rounded,
                  size: 38,
                  color: AppColors.ink,
                ),
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'Tanya Seputar Coretax DJP',
              textAlign: TextAlign.center,
              style: _f(26, height: 1.2),
            ),
            const SizedBox(height: 12),
            Text(
              'Jawaban disusun langsung berdasarkan Buku Panduan Resmi Coretax DJP lengkap dengan rujukan modul dan halaman.',
              textAlign: TextAlign.center,
              style: _f(
                14.5,
                color: AppColors.ink.withOpacity(0.78),
                height: 1.5,
              ),
            ),
            const SizedBox(height: 22),
            _buildOrnamentDivider(),
            const SizedBox(height: 18),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Pertanyaan Pemantik',
                style: _f(16, color: AppColors.burnt, letterSpacing: 0.3),
              ),
            ),
            const SizedBox(height: 10),
            ..._suggestedPrompts.map(_buildPromptCard),
          ],
        ),
      ),
    );
  }

  Widget _buildPromptCard(String prompt) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.paper,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          splashColor: AppColors.amber.withOpacity(0.3),
          highlightColor: AppColors.amber.withOpacity(0.15),
          onTap: () => _sendMessage(prompt),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.line, width: 1),
            ),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    width: 5,
                    decoration: const BoxDecoration(
                      color: AppColors.amber,
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(9),
                        bottomLeft: Radius.circular(9),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Text(prompt, style: _f(14.5, height: 1.35)),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.only(right: 12),
                    child: Icon(
                      Icons.arrow_outward_rounded,
                      size: 18,
                      color: AppColors.burnt,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  MarkdownStyleSheet _markdownStyle() {
    final body = _f(15, height: 1.55);
    return MarkdownStyleSheet(
      p: body,
      pPadding: const EdgeInsets.only(bottom: 2),
      strong: _f(
        15,
        color: AppColors.burnt,
        height: 1.55,
      ).copyWith(fontWeight: FontWeight.w400),
      em: body.copyWith(fontStyle: FontStyle.italic),
      h1: _f(22, height: 1.3),
      h2: _f(19, color: AppColors.burnt, height: 1.3),
      h3: _f(17, color: AppColors.burnt, height: 1.3),
      listBullet: _f(15, color: AppColors.burnt),
      listIndent: 20,
      a: _f(15, color: AppColors.burnt).copyWith(
        decoration: TextDecoration.underline,
        decorationColor: AppColors.burnt,
      ),
      code: TextStyle(
        fontFamily: 'monospace',
        fontSize: 13,
        color: AppColors.ink,
        backgroundColor: AppColors.paperDeep,
      ),
      codeblockPadding: const EdgeInsets.all(12),
      codeblockDecoration: BoxDecoration(
        color: AppColors.paperDeep,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.line),
      ),
      blockquotePadding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
      blockquoteDecoration: const BoxDecoration(
        color: AppColors.cream,
        border: Border(left: BorderSide(color: AppColors.amber, width: 4)),
      ),
      horizontalRuleDecoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      tableHead: _f(14.5, color: AppColors.burnt),
      tableBody: _f(14.5),
      tableBorder: TableBorder.all(color: AppColors.line, width: 1),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    );
  }

  Widget _buildBotAvatar() {
    return Container(
      width: 28,
      height: 28,
      margin: const EdgeInsets.only(top: 2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.amber,
        border: Border.all(color: AppColors.ink, width: 1.2),
      ),
      child: const Icon(
        Icons.account_balance_rounded,
        size: 14,
        color: AppColors.ink,
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage message) {
    if (message.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 16, left: 56),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
          decoration: const BoxDecoration(
            color: AppColors.ink,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(14),
              topRight: Radius.circular(14),
              bottomLeft: Radius.circular(14),
              bottomRight: Radius.circular(3),
            ),
            boxShadow: [
              BoxShadow(color: AppColors.burnt, offset: Offset(2, 2)),
            ],
          ),
          child: Text(
            message.text,
            style: _f(15, color: AppColors.cream, height: 1.4),
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildBotAvatar(),
        const SizedBox(width: 8),
        Flexible(
          child: Container(
            margin: const EdgeInsets.only(bottom: 18, right: 14),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: AppColors.paper,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(3),
                topRight: Radius.circular(14),
                bottomLeft: Radius.circular(14),
                bottomRight: Radius.circular(14),
              ),
              border: Border.all(color: AppColors.ink, width: 1.2),
              boxShadow: const [
                BoxShadow(color: AppColors.amber, offset: Offset(2, 2)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (message.text.isEmpty && message.isStreaming)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.burnt,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Mencari panduan Coretax...',
                        style: _f(
                          13.5,
                          color: AppColors.ink.withOpacity(0.75),
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  )
                else
                  MarkdownBody(
                    data: message.text + (message.isStreaming ? ' ▍' : ''),
                    selectable: true,
                    styleSheet: _markdownStyle(),
                  ),
                if (!message.isStreaming && message.sources.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _buildOrnamentDivider(),
                  const SizedBox(height: 10),
                  Text(
                    'Sumber Referensi',
                    style: _f(14, color: AppColors.burnt, letterSpacing: 0.3),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: message.sources.map(_buildSourceChip).toList(),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSourceChip(SourceCitation src) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.cream,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.burnt, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.menu_book_rounded, size: 14, color: AppColors.burnt),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '${src.modul} • ${src.halaman}',
              style: _f(12.5),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputBar() {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.cream,
        border: Border(top: BorderSide(color: AppColors.ink, width: 1.2)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendMessage(),
                  enabled: !_isGenerating,
                  style: _f(15),
                  cursorColor: AppColors.burnt,
                  decoration: InputDecoration(
                    hintText: 'Tulis pertanyaan seputar Coretax...',
                    hintStyle: _f(14.5, color: AppColors.ink.withOpacity(0.5)),
                    filled: true,
                    fillColor: AppColors.paper,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: AppColors.ink,
                        width: 1.2,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: AppColors.ink,
                        width: 1.2,
                      ),
                    ),
                    disabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: AppColors.line,
                        width: 1,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: AppColors.burnt,
                        width: 2,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                onTap: _isGenerating ? null : () => _sendMessage(),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: _isGenerating
                        ? AppColors.paperDeep
                        : AppColors.amber,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.ink, width: 1.2),
                    boxShadow: _isGenerating
                        ? const []
                        : const [
                            BoxShadow(
                              color: AppColors.ink,
                              offset: Offset(2, 2),
                            ),
                          ],
                  ),
                  child: Icon(
                    Icons.send_rounded,
                    size: 22,
                    color: _isGenerating
                        ? AppColors.ink.withOpacity(0.4)
                        : AppColors.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
//  DIALOG PENGATURAN ALAMAT SERVER
// ─────────────────────────────────────────────────────────────
class _ServerSettingsDialog extends StatefulWidget {
  final String initialUrl;
  const _ServerSettingsDialog({required this.initialUrl});

  @override
  State<_ServerSettingsDialog> createState() => _ServerSettingsDialogState();
}

class _ServerSettingsDialogState extends State<_ServerSettingsDialog> {
  late final TextEditingController _urlController = TextEditingController(
    text: widget.initialUrl,
  );

  String? _error;
  String? _testMessage;
  bool _testOk = false;
  bool _testing = false;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  void _applyText(String value) {
    _urlController.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(() {
      _error = null;
      _testMessage = null;
    });
  }

  Future<void> _testConnection() async {
    final url = normalizeServerUrl(_urlController.text);
    if (url == null) {
      setState(() {
        _error = 'Alamat tidak valid. Contoh: http://10.0.2.2:8000';
        _testMessage = null;
      });
      return;
    }

    setState(() {
      _error = null;
      _testing = true;
      _testMessage = null;
    });

    try {
      final response = await http
          .get(Uri.parse('$url/api/prompts'))
          .timeout(const Duration(seconds: 6));
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = response.statusCode == 200;
        _testMessage = _testOk
            ? 'Terhubung ke server.'
            : 'Server merespons dengan status ${response.statusCode}.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testMessage = 'Tidak dapat terhubung. Periksa alamat dan server.';
      });
    }
  }

  void _save() {
    final url = normalizeServerUrl(_urlController.text);
    if (url == null) {
      setState(() {
        _error = 'Alamat tidak valid. Contoh: http://10.0.2.2:8000';
      });
      return;
    }
    Navigator.of(context).pop(url);
  }

  OutlineInputBorder _border(Color color, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: color, width: width),
  );

  Widget _presetChip(String label, String value) {
    return ActionChip(
      label: Text(label, style: _f(12.5)),
      backgroundColor: AppColors.cream,
      side: const BorderSide(color: AppColors.line),
      visualDensity: VisualDensity.compact,
      onPressed: () => _applyText(value),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.ink, width: 1.2),
      ),
      title: Text('Alamat Server', style: _f(24)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Isi alamat backend FastAPI yang sedang aktif. Berguna bila link Cloudflare Tunnel berganti.',
              style: _f(
                13.5,
                color: AppColors.ink.withOpacity(0.78),
                height: 1.45,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _urlController,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              style: _f(14.5),
              cursorColor: AppColors.burnt,
              onChanged: (_) => setState(() {
                _error = null;
                _testMessage = null;
              }),
              decoration: InputDecoration(
                hintText: 'https://xxxx.trycloudflare.com',
                hintStyle: _f(14, color: AppColors.ink.withOpacity(0.5)),
                errorText: _error,
                errorStyle: _f(12.5, color: Colors.red.shade800),
                filled: true,
                fillColor: AppColors.cream,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                border: _border(AppColors.ink, 1.2),
                enabledBorder: _border(AppColors.ink, 1.2),
                focusedBorder: _border(AppColors.burnt, 2),
                errorBorder: _border(Colors.red.shade800, 1.2),
                focusedErrorBorder: _border(Colors.red.shade800, 2),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 0,
              children: [
                _presetChip('Emulator Android', 'http://10.0.2.2:8000'),
                _presetChip('Localhost', 'http://localhost:8000'),
                _presetChip('WiFi lokal', 'http://192.168.'),
                _presetChip('Tunnel', 'https://'),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _testing ? null : _testConnection,
                  icon: _testing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering_rounded, size: 18),
                  label: Text('Tes koneksi', style: _f(13.5)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.ink,
                    side: const BorderSide(color: AppColors.ink),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                if (_testMessage != null)
                  Expanded(
                    child: Row(
                      children: [
                        Icon(
                          _testOk
                              ? Icons.check_circle_rounded
                              : Icons.error_rounded,
                          size: 16,
                          color: _testOk
                              ? AppColors.burnt
                              : Colors.red.shade800,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            _testMessage!,
                            style: _f(
                              12.5,
                              color: _testOk
                                  ? AppColors.ink
                                  : Colors.red.shade800,
                              height: 1.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      actions: [
        TextButton(
          onPressed: () => _applyText(defaultBaseUrl),
          style: TextButton.styleFrom(foregroundColor: AppColors.burnt),
          child: Text('Reset', style: _f(14, color: AppColors.burnt)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: AppColors.ink),
          child: Text('Batal', style: _f(14)),
        ),
        FilledButton(
          onPressed: _save,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.amber,
            foregroundColor: AppColors.ink,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: const BorderSide(color: AppColors.ink, width: 1.2),
            ),
          ),
          child: Text('Simpan', style: _f(14)),
        ),
      ],
    );
  }
}
