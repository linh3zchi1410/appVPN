import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';
import '../models/vpn_models.dart';
import '../services/singbox_config_builder.dart';
import '../services/vpn_controller.dart';
import '../utils/formatters.dart';

class HomeScreen extends StatefulWidget {
  final VpnController controller;

  const HomeScreen({super.key, required this.controller});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  VpnController get ctrl => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ctrl.refreshIfStale();
    }
  }

  Future<void> _onToggleVpn() async {
    try {
      await ctrl.toggleConnection();
    } catch (e) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1A183D),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text(
            'Không thể kết nối VPN',
            style: TextStyle(color: Color(0xFFFCA5A5), fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: SelectableText(
              e.toString(),
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                _showDiagnostics();
              },
              child: const Text('Xem nhật ký lỗi', style: TextStyle(color: Color(0xFF38BDF8))),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
              child: const Text('Đóng', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _showDiagnostics() async {
    final report = await ctrl.collectDiagnostics();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141533),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Nhật ký chẩn đoán VPN',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16),
        ),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: SingleChildScrollView(
            child: SelectableText(
              report,
              style: const TextStyle(
                color: Color(0xFFE2E8F0),
                fontSize: 11.5,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: report));
              Navigator.pop(ctx);
              _showToast('Đã sao chép nhật ký lỗi');
            },
            icon: const Icon(Icons.copy_rounded, size: 16, color: Color(0xFF38BDF8)),
            label: const Text('Copy log', style: TextStyle(color: Color(0xFF38BDF8))),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
            child: const Text('Đóng', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<void> _onRefreshServers() async {
    try {
      await ctrl.refreshSubscriptionAndServers();
      if (!mounted) return;
      _showToast('Đã cập nhật ${ctrl.servers.length} máy chủ từ vpn5g.online');
    } catch (e) {
      if (!mounted) return;
      _showToast(e.toString(), isError: true);
    }
  }

  Future<void> _onSelectFastest() async {
    final found = await ctrl.selectFastestServer();
    if (!mounted) return;
    final best = ctrl.selectedServer;
    if (found && best != null) {
      _showToast('Đã chọn máy chủ nhanh nhất: ${best.name} (${best.pingMs} ms)');
    } else {
      _showToast('Không tìm thấy máy chủ phản hồi ping', isError: true);
    }
  }

  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A183D),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Đăng xuất tài khoản?', style: TextStyle(color: Colors.white)),
        content: const Text(
          'VPN hiện tại sẽ ngắt kết nối và bạn cần đăng nhập lại để tải danh sách máy chủ.',
          style: TextStyle(color: Colors.white70, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy', style: TextStyle(color: Colors.white70)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEC4161)),
            child: const Text('Đăng xuất', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ctrl.logout();
    }
  }

  Future<void> _openWeb(String url) async {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  void _showToast(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        backgroundColor: isError ? const Color(0xFFDC2626) : const Color(0xFF0284C7),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ctrl,
      builder: (context, _) {
        final sub = ctrl.subscription;
        final activeNode = ctrl.selectedServer;
        final connected = ctrl.isConnected;
        final busy = ctrl.isConnecting || ctrl.isActionBusy;

        return Scaffold(
          backgroundColor: const Color(0xFF0F1028),
          appBar: AppBar(
            backgroundColor: const Color(0xFF151637),
            elevation: 0,
            titleSpacing: 16,
            title: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/icon/app_icon.png',
                    width: 34,
                    height: 34,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 10),
                const Text(
                  AppConfig.appName,
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 17,
                    letterSpacing: 0.6,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Nhật ký lỗi / Chẩn đoán',
                onPressed: _showDiagnostics,
                icon: const Icon(Icons.bug_report_outlined, color: Color(0xFFFCD34D)),
              ),
              IconButton(
                tooltip: 'Làm mới máy chủ',
                onPressed: ctrl.isRefreshing ? null : _onRefreshServers,
                icon: ctrl.isRefreshing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
                      )
                    : const Icon(Icons.refresh_rounded, color: Color(0xFF38BDF8)),
              ),
              IconButton(
                tooltip: 'Đăng xuất',
                onPressed: _confirmLogout,
                icon: const Icon(Icons.logout_rounded, color: Color(0xFFFCA5A5)),
              ),
            ],
          ),
          body: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF151637), Color(0xFF0F1028), Color(0xFF0A0B1E)],
              ),
            ),
            child: RefreshIndicator(
              onRefresh: _onRefreshServers,
              color: const Color(0xFF38BDF8),
              backgroundColor: const Color(0xFF1B1C42),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                children: [
                  _buildSubscriptionCard(sub),
                  const SizedBox(height: 16),
                  _buildPowerCard(
                    connected: connected,
                    busy: busy,
                    activeNode: activeNode,
                    durationText: ctrl.formattedDuration,
                    statusLabel: ctrl.statusLabel,
                    statusMessage: ctrl.status.message,
                  ),
                  const SizedBox(height: 18),
                  _buildServerToolbar(),
                  const SizedBox(height: 10),
                  if (ctrl.servers.isEmpty)
                    _buildEmptyServersCard(sub)
                  else
                    ...List.generate(
                      ctrl.servers.length,
                      (idx) => _buildServerTile(idx, ctrl.servers[idx]),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSubscriptionCard(UserSubscription? sub) {
    final hasPlan = sub?.hasPlan ?? false;
    final expired = sub?.isExpired ?? false;
    final daysLeft = sub?.daysRemaining;

    Color statusBg;
    Color statusFg;
    String statusText;

    if (!hasPlan) {
      statusBg = const Color(0xFFF59E0B).withOpacity(0.18);
      statusFg = const Color(0xFFFCD34D);
      statusText = 'Chưa có gói';
    } else if (expired) {
      statusBg = const Color(0xFFEF4444).withOpacity(0.2);
      statusFg = const Color(0xFFFCA5A5);
      statusText = 'Đã hết hạn';
    } else if (daysLeft == null) {
      statusBg = const Color(0xFF10B981).withOpacity(0.18);
      statusFg = const Color(0xFF6EE7B7);
      statusText = 'Vĩnh viễn';
    } else {
      statusBg = const Color(0xFF10B981).withOpacity(0.18);
      statusFg = const Color(0xFF6EE7B7);
      statusText = 'Còn $daysLeft ngày';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1D224D), Color(0xFF17183B)],
        ),
        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.32)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0284C7).withOpacity(0.16),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sub?.email.isNotEmpty == true ? sub!.email : (ctrl.savedEmail ?? ''),
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withOpacity(0.68),
                        fontWeight: FontWeight.w500,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      sub?.planName ?? 'Đang tải thông tin gói...',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: statusFg.withOpacity(0.45)),
                ),
                child: Text(
                  statusText,
                  style: TextStyle(
                    color: statusFg,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: sub?.usedRatio ?? 0,
              minHeight: 7,
              backgroundColor: Colors.white.withOpacity(0.1),
              valueColor: AlwaysStoppedAnimation<Color>(
                expired ? const Color(0xFFEF4444) : const Color(0xFF38BDF8),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _infoPill(
                icon: Icons.event_available_rounded,
                label: 'Hết hạn: ${formatExpiryDate(sub?.expiredAt)}',
                color: const Color(0xFF38BDF8),
              ),
              _infoPill(
                icon: Icons.data_usage_rounded,
                label:
                    '${formatBytes(sub?.usedBytes ?? 0)} / ${formatBytes(sub?.transferEnableBytes ?? 0)}',
                color: const Color(0xFFA78BFA),
              ),
              if (sub?.dnameSni != null && sub!.dnameSni!.isNotEmpty)
                _infoPill(
                  icon: Icons.hub_rounded,
                  label: 'SNI: ${sub.dnameSni}',
                  color: const Color(0xFF34D399),
                ),
            ],
          ),
          if (!hasPlan || expired) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _openWeb(AppConfig.buyPlanUrl),
                icon: const Icon(Icons.shopping_bag_outlined, size: 17),
                label: Text(expired ? 'Gia hạn gói trên vpn5g.online' : 'Mua gói VPN trên web'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF38BDF8),
                  side: BorderSide(color: const Color(0xFF38BDF8).withOpacity(0.55)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _infoPill({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(0.32)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withOpacity(0.92),
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPowerCard({
    required bool connected,
    required bool busy,
    required VpnServerNode? activeNode,
    required String durationText,
    required String statusLabel,
    required String? statusMessage,
  }) {
    final List<Color> orbGradient = connected
        ? [const Color(0xFF10B981), const Color(0xFF06B6D4)]
        : busy
            ? [const Color(0xFFF59E0B), const Color(0xFFEC4899)]
            : [const Color(0xFFEC4161), const Color(0xFF7461F1)];

    final Color glowColor = connected
        ? const Color(0xFF10B981)
        : busy
            ? const Color(0xFFF59E0B)
            : const Color(0xFF8B5CF6);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        color: const Color(0xFF16173B),
        border: Border.all(color: glowColor.withValues(alpha: 0.38), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: glowColor.withValues(alpha: 0.18),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: busy ? null : _onToggleVpn,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              width: 124,
              height: 124,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: orbGradient,
                ),
                boxShadow: [
                  BoxShadow(
                    color: glowColor.withValues(alpha: 0.5),
                    blurRadius: 30,
                    spreadRadius: 3,
                  ),
                ],
              ),
              child: Center(
                child: busy
                    ? const SizedBox(
                        width: 36,
                        height: 36,
                        child: CircularProgressIndicator(
                          strokeWidth: 3.2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(
                        Icons.power_settings_new_rounded,
                        size: 54,
                        color: Colors.white,
                      ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            connected
                ? 'ĐÃ KẾT NỐI VPN'
                : busy
                    ? statusLabel
                    : 'NHẤN ĐỂ KẾT NỐI',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
              color: connected ? const Color(0xFF6EE7B7) : Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            activeNode != null
                ? '${activeNode.protocol} • ${activeNode.name}'
                : 'Chưa chọn máy chủ',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.72),
              fontWeight: FontWeight.w500,
            ),
          ),
          if (statusMessage != null && statusMessage.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              statusMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11.5,
                color: Color(0xFFFCA5A5),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (Platform.isWindows) ...[
            if (connected && ctrl.windowsExitIp != null) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.45)),
                ),
                child: Text(
                  'IP hiện tại: ${ctrl.windowsExitIp}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF6EE7B7),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            _buildWindowsModeSelector(busy: busy),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _metricBox('Thời gian kết nối', durationText, const Color(0xFF38BDF8)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: ctrl.isRefreshing ? null : _onRefreshServers,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF38BDF8).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFF38BDF8).withValues(alpha: 0.42),
                      ),
                    ),
                    child: Column(
                      children: [
                        Text(
                          'Tự động mỗi 30p',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: Colors.white.withValues(alpha: 0.65),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (ctrl.isRefreshing)
                              const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFF38BDF8),
                                ),
                              )
                            else
                              const Icon(
                                Icons.refresh_rounded,
                                size: 15,
                                color: Color(0xFF38BDF8),
                              ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                ctrl.isRefreshing ? 'Đang làm mới...' : 'Làm mới server',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF38BDF8),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWindowsModeSelector({required bool busy}) {
    final isProxy = ctrl.windowsMode == WindowsVpnMode.systemProxy;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: busy ? null : () => ctrl.setWindowsMode(WindowsVpnMode.systemProxy),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  gradient: isProxy
                      ? const LinearGradient(colors: [Color(0xFF06B6D4), Color(0xFF2563EB)])
                      : null,
                ),
                child: Text(
                  'Proxy hệ thống',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: isProxy ? Colors.white : Colors.white60,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: busy ? null : () => ctrl.setWindowsMode(WindowsVpnMode.tun),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  gradient: !isProxy
                      ? const LinearGradient(colors: [Color(0xFF7C3AED), Color(0xFFEC4899)])
                      : null,
                ),
                child: Text(
                  'VPN toàn máy (TUN)',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: !isProxy ? Colors.white : Colors.white60,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _metricBox(String title, String value, Color accent) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Column(
        children: [
          Text(
            title,
            style: TextStyle(fontSize: 10.5, color: Colors.white.withOpacity(0.6)),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: accent,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildServerToolbar() {
    return Row(
      children: [
        Expanded(
          child: Text(
            'Máy chủ VPN (${ctrl.servers.length})',
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ),
        _smallActionChip(
          icon: Icons.speed_rounded,
          label: ctrl.isPingingAll ? 'Đang ping...' : 'Ping tất cả',
          color: const Color(0xFF38BDF8),
          onTap: ctrl.isPingingAll || ctrl.servers.isEmpty ? null : ctrl.pingAllServers,
        ),
        const SizedBox(width: 6),
        _smallActionChip(
          icon: Icons.auto_awesome_rounded,
          label: 'Nhanh nhất',
          color: const Color(0xFF34D399),
          onTap: ctrl.isPingingAll || ctrl.servers.isEmpty ? null : _onSelectFastest,
        ),
      ],
    );
  }

  Widget _smallActionChip({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withOpacity(onTap == null ? 0.06 : 0.16),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(onTap == null ? 0.18 : 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildServerTile(int index, VpnServerNode node) {
    final selected = index == ctrl.selectedIndex;
    final protoColor = _protocolColor(node.protocol);

    return GestureDetector(
      onTap: () => ctrl.selectServer(index),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: selected ? const Color(0xFF212656) : const Color(0xFF161736),
          border: Border.all(
            color: selected
                ? const Color(0xFF38BDF8)
                : Colors.white.withOpacity(0.08),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
              color: selected ? const Color(0xFF38BDF8) : Colors.white38,
              size: 22,
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    node.name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: protoColor.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          node.protocol,
                          style: TextStyle(
                            color: protoColor,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          node.sni != null && node.sni!.isNotEmpty
                              ? 'SNI: ${node.sni}'
                              : '${node.host}:${node.port}',
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.52),
                            fontSize: 11,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              onTap: node.isPinging ? null : () => ctrl.pingServer(index),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _pingColor(node.pingMs).withOpacity(0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _pingColor(node.pingMs).withOpacity(0.4),
                  ),
                ),
                child: node.isPinging
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF38BDF8),
                        ),
                      )
                    : Text(
                        _pingText(node.pingMs),
                        style: TextStyle(
                          color: _pingColor(node.pingMs),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyServersCard(UserSubscription? sub) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: const Color(0xFF161736),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Column(
        children: [
          Icon(Icons.cloud_off_rounded, size: 40, color: Colors.white.withOpacity(0.45)),
          const SizedBox(height: 10),
          const Text(
            'Chưa có máy chủ khả dụng',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15),
          ),
          const SizedBox(height: 6),
          Text(
            (sub?.hasPlan ?? false)
                ? 'Hãy bấm nút Làm mới để đồng bộ lại danh sách máy chủ.'
                : 'Tài khoản của bạn chưa có gói VPN. Hãy mua gói trên web vpn5g.online rồi bấm Làm mới.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withOpacity(0.65), fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            onPressed: ctrl.isRefreshing ? null : _onRefreshServers,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Làm mới máy chủ'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2563EB),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ],
      ),
    );
  }

  Color _protocolColor(String protocol) {
    switch (protocol.toUpperCase()) {
      case 'VMESS':
        return const Color(0xFF38BDF8);
      case 'TROJAN':
        return const Color(0xFFF472B6);
      case 'VLESS':
        return const Color(0xFFA78BFA);
      case 'SS':
        return const Color(0xFF34D399);
      default:
        return const Color(0xFFFBBF24);
    }
  }

  Color _pingColor(int? ms) {
    if (ms == null) return const Color(0xFF94A3B8);
    if (ms <= 0) return const Color(0xFFF87171);
    if (ms < 120) return const Color(0xFF34D399);
    if (ms < 280) return const Color(0xFFFBBF24);
    return const Color(0xFFF87171);
  }

  String _pingText(int? ms) {
    if (ms == null) return 'Ping';
    if (ms <= 0) return 'Timeout';
    return '$ms ms';
  }
}
