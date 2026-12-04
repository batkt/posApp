import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

class AppUpdateDialog extends StatelessWidget {
  const AppUpdateDialog({super.key, required this.versionData});

  final Map<String, dynamic> versionData;

  static Future<void> show(
    BuildContext context,
    Map<String, dynamic> versionData,
  ) {
    final isForce = versionData['isForceUpdate'] == true;
    return showDialog<void>(
      context: context,
      barrierDismissible: !isForce,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => AppUpdateDialog(versionData: versionData),
    );
  }

  Future<void> _launchUpdate() async {
    final raw = versionData['updateUrl']?.toString().trim() ?? '';
    if (raw.isEmpty) return;
    final url = Uri.tryParse(raw);
    if (url == null) return;
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isForce = versionData['isForceUpdate'] == true;

    final currentVersion =
        versionData['currentVersion']?.toString().trim() ?? '';
    final newVersion = versionData['version']?.toString().trim() ?? '';
    final rawMessage = versionData['message']?.toString().trim() ?? '';
    final message = rawMessage.isNotEmpty
        ? rawMessage
        : (isForce
            ? 'Аппыг үргэлжлүүлэн ашиглахын тулд\nшинэ хувилбарыг татаж суулгана уу.'
            : 'Шинэ боломжууд болон сайжруулалтыг ашиглахын тулд шинэ хувилбарыг татаж суулгана уу.');

    final accentColor = colorScheme.primary;
    final cardColor = isDark ? const Color(0xFF181A20) : Colors.white;
    final pillColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFFF3F4F6);
    final mutedTextColor = isDark ? Colors.white60 : const Color(0xFF6B7280);

    return PopScope(
      canPop: !isForce,
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.topCenter,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(24, 50, 24, 24),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.2),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isForce
                          ? 'Шинэчлэлт шаардлагатай'
                          : 'Шинэ хувилбар гарлаа',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    if (newVersion.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: pillColor,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (currentVersion.isNotEmpty) ...[
                              Text(
                                currentVersion,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: mutedTextColor,
                                  decoration: TextDecoration.lineThrough,
                                  decorationColor: mutedTextColor,
                                ),
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                child: Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 14,
                                  color: mutedTextColor,
                                ),
                              ),
                            ],
                            Text(
                              newVersion,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: accentColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.45,
                        color: mutedTextColor,
                      ),
                    ),
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: FilledButton(
                        onPressed: _launchUpdate,
                        style: FilledButton.styleFrom(
                          backgroundColor: accentColor,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text(
                          'Шинэчлэх',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    if (!isForce) ...[
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(
                          'Дараа',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: mutedTextColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Positioned(
                top: -32,
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: cardColor,
                      width: 3.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: accentColor.withValues(alpha: 0.35),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.download_rounded,
                    color: Colors.white,
                    size: 30,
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
