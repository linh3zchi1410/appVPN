import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sing_box_flutter/sing_box_flutter.dart';

import '../config/app_config.dart';
import '../models/vpn_models.dart';
import 'singbox_config_builder.dart';
import 'v2board_api.dart';

class VpnController extends ChangeNotifier {
  static const _kAuthDataKey = 'vpn5g_auth_data';
  static const _kEmailKey = 'vpn5g_email';
  static const _kSelectedNodeNameKey = 'vpn5g_selected_node';
  static const _kConnectedAtKey = 'vpn5g_connected_at';
  static const _kWinModeKey = 'vpn5g_win_mode';
  static const _nativeInfoChannel = MethodChannel('vpn5g/native_info');
  static const Duration _autoRefreshInterval = Duration(minutes: 30);

  final V2BoardApi _api = V2BoardApi();
  final SingBoxFlutter _vpn = SingBoxFlutter();

  StreamSubscription<VpnStatus>? _statusSub;
  StreamSubscription<SingBoxLog>? _logSub;
  Timer? _durationTimer;
  Timer? _autoRefreshTimer;
  Timer? _winWatchTimer;

  // Windows direct official sing-box.exe runner (Hiddify-style System Proxy & TUN)
  Process? _winProcess;
  bool _winExternalRunning = false;
  String? _winLastError;
  bool _winManualStop = false;
  WindowsVpnMode _windowsMode = WindowsVpnMode.systemProxy;
  String? _windowsExitIp;

  bool _isBootstrapping = true;
  bool _isRefreshing = false;
  bool _isPingingAll = false;
  bool _isActionBusy = false;
  bool _engineReady = false;

  String? _authData;
  String? _savedEmail;
  String? _errorMessage;
  UserSubscription? _subscription;
  List<VpnServerNode> _servers = [];
  int _selectedIndex = 0;

  VpnStatus _status = const VpnStatus(state: VpnConnectionState.disconnected);
  DateTime? _connectedAt;
  DateTime? _lastRefreshedAt;
  Duration _connectedDuration = Duration.zero;
  String _coreVersion = 'sing-box';

  String _runtimeBundleId = AppConfig.iosBundleId;
  String _runtimeExtensionId = AppConfig.iosExtensionBundleId;
  String _runtimeGroupId = AppConfig.iosGroupId;
  String _idDetectSource = 'default';
  String _provGroups = 'n/a';
  String _provNetExt = 'n/a';

  final List<String> _debugLogs = [];

  bool get isBootstrapping => _isBootstrapping;
  bool get isRefreshing => _isRefreshing;
  bool get isPingingAll => _isPingingAll;
  bool get isActionBusy => _isActionBusy;
  bool get isLoggedIn => _authData != null && _authData!.isNotEmpty;
  String? get savedEmail => _savedEmail;
  String? get errorMessage => _errorMessage;
  UserSubscription? get subscription => _subscription;
  List<VpnServerNode> get servers => List.unmodifiable(_servers);
  int get selectedIndex => _selectedIndex;
  VpnStatus get status => _status;
  String get coreVersion => _coreVersion;
  List<String> get debugLogs => List.unmodifiable(_debugLogs);
  WindowsVpnMode get windowsMode => _windowsMode;
  String? get windowsExitIp => _windowsExitIp;

  VpnServerNode? get selectedServer {
    if (_servers.isEmpty) return null;
    if (_selectedIndex < 0 || _selectedIndex >= _servers.length) {
      return _servers.first;
    }
    return _servers[_selectedIndex];
  }

  bool get isConnected => _status.state == VpnConnectionState.connected;

  bool get isConnecting =>
      _status.state == VpnConnectionState.connecting ||
      _status.state == VpnConnectionState.disconnecting;

  String get formattedDuration {
    final total = _connectedDuration.inSeconds;
    final h = (total ~/ 3600).toString().padLeft(2, '0');
    final m = ((total % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String get statusLabel {
    switch (_status.state) {
      case VpnConnectionState.connected:
        return 'ĐÃ KẾT NỐI';
      case VpnConnectionState.connecting:
        return 'ĐANG KẾT NỐI...';
      case VpnConnectionState.disconnecting:
        return 'ĐANG NGẮT...';
      case VpnConnectionState.error:
        return 'LỖI KẾT NỐI';
      case VpnConnectionState.disconnected:
        return 'CHƯA KẾT NỐI';
    }
  }

  void _log(String msg) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    _debugLogs.insert(0, '[$ts] $msg');
    if (_debugLogs.length > 100) {
      _debugLogs.removeRange(100, _debugLogs.length);
    }
    debugPrint('[VPN5G] $msg');
  }

  Future<void> bootstrap() async {
    _isBootstrapping = true;
    notifyListeners();

    try {
      await _detectAppleIdentifiers();
      await _initVpnEngine();

      final prefs = await SharedPreferences.getInstance();
      _authData = prefs.getString(_kAuthDataKey);
      _savedEmail = prefs.getString(_kEmailKey);

      if (isLoggedIn) {
        _startAutoRefreshTimer();
        try {
          await refreshSubscriptionAndServers(silent: true);
        } catch (e) {
          _log('Bootstrap refresh error: $e');
          if (e is V2BoardApiException && e.statusCode == 401) {
            await logout();
          } else {
            _errorMessage = e.toString();
          }
        }
      }
    } finally {
      _isBootstrapping = false;
      notifyListeners();
    }
  }

  Future<void> _detectAppleIdentifiers() async {
    if (!Platform.isIOS) return;
    try {
      final info = await _nativeInfoChannel.invokeMapMethod<String, dynamic>(
        'getBundleInfo',
      );
      if (info != null) {
        final bid = (info['bundleId'] ?? '').toString().trim();
        final extId = (info['extensionBundleId'] ?? '').toString().trim();
        final gid = (info['appGroup'] ?? '').toString().trim();
        final src = (info['source'] ?? 'native').toString().trim();
        _provGroups = (info['provGroups'] ?? 'n/a').toString().trim();
        _provNetExt = (info['provNetExt'] ?? 'n/a').toString().trim();
        if (bid.isNotEmpty) _runtimeBundleId = bid;
        if (extId.isNotEmpty) {
          _runtimeExtensionId = extId;
        } else if (bid.isNotEmpty) {
          _runtimeExtensionId = '$bid.PacketTunnel';
        }
        if (gid.isNotEmpty) {
          _runtimeGroupId = gid;
        } else if (bid.isNotEmpty) {
          _runtimeGroupId = 'group.$bid';
        }
        _idDetectSource = src;
        _log(
          'iOS IDs ($src): app=$_runtimeBundleId ext=$_runtimeExtensionId group=$_runtimeGroupId',
        );
      }
    } catch (e) {
      _log(
        'Using default iOS IDs ($_runtimeBundleId / $_runtimeExtensionId / $_runtimeGroupId): $e',
      );
    }
  }

  Future<void> _initVpnEngine({bool force = false}) async {
    if (Platform.isWindows) {
      if (_engineReady && !force) return;
      final exePath = _resolveWindowsSingBoxExe();
      if (exePath == null) {
        _log('Windows sing-box.exe not found next to app executable');
        return;
      }
      try {
        final res = await Process.run(exePath, const ['version']);
        final firstLine = res.stdout.toString().split('\n').first.trim();
        final match = RegExp(r'version\s+([0-9]+\.[0-9]+\.[0-9]+)').firstMatch(firstLine);
        _coreVersion = match?.group(1) ?? '1.14.9';
        _engineReady = true;
        _log('Windows sing-box.exe ready (version=$_coreVersion)');
      } catch (e) {
        _log('Windows sing-box version check error: $e');
      }

      final prefs = await SharedPreferences.getInstance();
      // Always use Hiddify-style System Proxy mode on Windows
      _windowsMode = WindowsVpnMode.systemProxy;

      // Check if an existing sing-box.exe is already running in background
      // (e.g., user closed the window with X while VPN was connected).
      if (_winProcess == null && await _isWindowsSingBoxRunning()) {
        _winExternalRunning = true;
        final savedTs = prefs.getInt(_kConnectedAtKey);
        _connectedAt = savedTs != null
            ? DateTime.fromMillisecondsSinceEpoch(savedTs)
            : DateTime.now();
        _connectedDuration = DateTime.now().difference(_connectedAt!);
        _log('Detected existing sing-box.exe running in background — re-attached');
        _handleStatusUpdate(const VpnStatus(state: VpnConnectionState.connected));
        _startWindowsWatchTimer();
        unawaited(_probeWindowsExitIp());
      }
      return;
    }

    if (_engineReady && !force) return;
    try {
      await _statusSub?.cancel();
      await _logSub?.cancel();

      // Preload persisted connected timestamp before attaching stream (iOS/Android)
      // so reopening the app after OS suspends UI preserves real VPN uptime.
      if (_connectedAt == null) {
        final prefs = await SharedPreferences.getInstance();
        final savedTs = prefs.getInt(_kConnectedAtKey);
        if (savedTs != null && savedTs > 0) {
          _connectedAt = DateTime.fromMillisecondsSinceEpoch(savedTs);
          _connectedDuration = DateTime.now().difference(_connectedAt!);
        }
      }

      await _vpn.initialize(
        applicationId: Platform.isWindows ? AppConfig.windowsAppId : null,
        appGroup: Platform.isIOS ? _runtimeGroupId : null,
        providerBundleIdentifier: Platform.isIOS ? _runtimeExtensionId : null,
        notificationTitle: AppConfig.appName,
      );

      _statusSub = _vpn.status.listen(
        _handleStatusUpdate,
        onError: (Object err) {
          _log('Status stream error: $err');
        },
      );

      _logSub = _vpn.logs.listen(
        (SingBoxLog entry) {
          _log('[core/${entry.level}] ${entry.message}');
        },
        onError: (_) {},
      );

      try {
        _coreVersion = await _vpn.getVersion();
      } catch (e) {
        _log('getVersion error: $e');
      }

      try {
        final current = await _vpn.getStatus();
        _handleStatusUpdate(current);
      } catch (e) {
        _log('getStatus error: $e');
      }

      _engineReady = true;
      _log('sing-box engine ready (version=$_coreVersion)');
    } catch (e) {
      _engineReady = false;
      _log('Engine init error: $e');
      rethrow;
    }
  }

  void _handleStatusUpdate(VpnStatus next) {
    final prevState = _status.state;
    _status = next;

    if (prevState != next.state || next.message != null) {
      final msgSuffix =
          (next.message != null && next.message!.trim().isNotEmpty)
              ? ' (${next.message})'
              : '';
      _log('State: ${prevState.name} -> ${next.state.name}$msgSuffix');
    }

    if (next.state == VpnConnectionState.connected) {
      if (_connectedAt == null) {
        _connectedAt = DateTime.now();
        _persistConnectedAt(_connectedAt);
      } else {
        _connectedDuration = DateTime.now().difference(_connectedAt!);
      }
      _startDurationTimer();
      _errorMessage = null;
    } else {
      _stopDurationTimer();
      if (next.state == VpnConnectionState.disconnected ||
          next.state == VpnConnectionState.error) {
        _persistConnectedAt(null);
      }
      if (next.state == VpnConnectionState.error) {
        _errorMessage = next.message ?? 'Không thể khởi động lõi sing-box.';
        _engineReady = false;
      }
    }
    notifyListeners();
  }

  Future<void> _persistConnectedAt(DateTime? ts) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (ts == null) {
        await prefs.remove(_kConnectedAtKey);
      } else {
        await prefs.setInt(_kConnectedAtKey, ts.millisecondsSinceEpoch);
      }
    } catch (_) {}
  }

  void _startDurationTimer() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_connectedAt != null) {
        _connectedDuration = DateTime.now().difference(_connectedAt!);
        notifyListeners();
      }
    });
  }

  void _stopDurationTimer() {
    _durationTimer?.cancel();
    _durationTimer = null;
    _connectedAt = null;
    _connectedDuration = Duration.zero;
  }

  void _startAutoRefreshTimer() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = Timer.periodic(_autoRefreshInterval, (_) async {
      if (!isLoggedIn || _isRefreshing) return;
      _log('Auto-refresh (30m) triggered');
      try {
        await refreshSubscriptionAndServers(silent: true);
      } catch (e) {
        _log('Auto-refresh (30m) skipped: $e');
      }
    });
  }

  void _stopAutoRefreshTimer() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
  }

  /// Called when app resumes from background — triggers refresh if >= 30 minutes elapsed.
  Future<void> refreshIfStale() async {
    if (!isLoggedIn || _isRefreshing) return;
    final last = _lastRefreshedAt;
    if (last == null || DateTime.now().difference(last) >= _autoRefreshInterval) {
      _log('Resume auto-refresh (>= 30m elapsed)');
      try {
        await refreshSubscriptionAndServers(silent: true);
      } catch (e) {
        _log('Resume auto-refresh skipped: $e');
      }
    }
  }

  Future<void> login(String email, String password) async {
    _errorMessage = null;
    notifyListeners();

    final authData = await _api.login(email: email, password: password);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAuthDataKey, authData);
    await prefs.setString(_kEmailKey, email.trim());

    _authData = authData;
    _savedEmail = email.trim();
    _log('Login OK: $_savedEmail');
    _startAutoRefreshTimer();
    notifyListeners();

    await refreshSubscriptionAndServers();
  }

  String _stripAnsi(String input) {
    return input.replaceAll(RegExp(r'\x1B\[[0-9;]*[mK]'), '');
  }

  Future<bool> _isWindowsSingBoxRunning() async {
    try {
      final res = await Process.run(
        'tasklist',
        const ['/FI', 'IMAGENAME eq sing-box.exe', '/FO', 'CSV', '/NH'],
      );
      return res.stdout.toString().toLowerCase().contains('sing-box.exe');
    } catch (_) {
      return false;
    }
  }

  void _startWindowsWatchTimer() {
    _winWatchTimer?.cancel();
    _winWatchTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!_winExternalRunning || _winProcess != null) {
        _winWatchTimer?.cancel();
        return;
      }
      final alive = await _isWindowsSingBoxRunning();
      if (!alive && _winExternalRunning) {
        _winExternalRunning = false;
        _winWatchTimer?.cancel();
        _log('Background sing-box.exe exited');
        _handleStatusUpdate(const VpnStatus(state: VpnConnectionState.disconnected));
      }
    });
  }

  String? _resolveWindowsSingBoxExe() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidate = '$exeDir${Platform.pathSeparator}sing-box.exe';
    if (File(candidate).existsSync()) return candidate;
    return null;
  }

  /// Switches between Hiddify-style System Proxy and Full TUN mode on Windows.
  Future<void> setWindowsMode(WindowsVpnMode mode) async {
    if (_windowsMode == mode) return;
    final wasConnected = isConnected;
    _windowsMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kWinModeKey,
        mode == WindowsVpnMode.tun ? 'tun' : 'systemProxy',
      );
    } catch (_) {}
    _log('Windows mode switched to ${mode.name}');
    if (wasConnected) {
      await disconnect();
      await connect();
    }
  }

  /// Clears any stale Windows System Proxy (e.g., left behind by Hiddify/Clash
  /// or a force-killed sing-box) and notifies WinINet/browsers immediately.
  Future<void> _clearWindowsSystemProxy() async {
    if (!Platform.isWindows) return;
    try {
      await Process.run('reg', const [
        'add',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
        '/v',
        'ProxyEnable',
        '/t',
        'REG_DWORD',
        '/d',
        '0',
        '/f',
      ]);
      // Notify Chrome/Edge/Windows immediately via WinINet InternetSetOption
      await Process.run('powershell', const [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-Command',
        r'Add-Type -Name W -Namespace N -MemberDefinition "[DllImport(\"wininet.dll\")] public static extern bool InternetSetOption(IntPtr h, int o, IntPtr b, int l);"; [N.W]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null; [N.W]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null',
      ]);
      _log('Cleared Windows System Proxy (ProxyEnable=0)');
    } catch (e) {
      _log('Clear Windows System Proxy warning: $e');
    }
  }

  /// Verifies real outbound internet connectivity through the local mixed proxy
  /// (127.0.0.1:12334) and records the active exit IP.
  Future<void> _probeWindowsExitIp() async {
    if (!Platform.isWindows) return;
    try {
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 6);
      client.findProxy = (_) => 'PROXY 127.0.0.1:${SingBoxConfigBuilder.windowsMixedPort}';
      final req = await client.getUrl(Uri.parse('https://api.ipify.org?format=json'));
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final body = await resp.transform(utf8.decoder).join();
      client.close(force: true);
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['ip'] != null) {
        _windowsExitIp = decoded['ip'].toString().trim();
        _log('Windows VPN verified! Exit IP=$_windowsExitIp');
        notifyListeners();
      }
    } catch (e) {
      _log('Exit IP probe warning: $e');
    }
  }

  Future<void> _connectWindows(VpnServerNode node) async {
    final exePath = _resolveWindowsSingBoxExe();
    if (exePath == null) {
      throw const V2BoardApiException(
        'Không tìm thấy lõi sing-box.exe trong thư mục cài đặt. Vui lòng cài lại app.',
      );
    }

    // Always clean up any previous/orphaned sing-box.exe & stale System Proxy
    _windowsExitIp = null;
    await _stopWindowsProcess(forceKillAll: true, updateState: false);

    final configJson = SingBoxConfigBuilder.buildConfig(
      node,
      isWindows: true,
      windowsMode: _windowsMode,
    );
    final configFile = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}vpn5g_singbox_config.json',
    );
    await configFile.writeAsString(configJson, flush: true);

    // 1. Validate config using official sing-box.exe
    final checkRes = await Process.run(exePath, ['check', '-c', configFile.path]);
    if (checkRes.exitCode != 0) {
      final err = _stripAnsi(
        checkRes.stderr.toString().trim().isNotEmpty
            ? checkRes.stderr.toString().trim()
            : checkRes.stdout.toString().trim(),
      );
      throw V2BoardApiException('Cấu hình sing-box không hợp lệ: $err');
    }
    _log('Windows sing-box config check OK (mode=${_windowsMode.name})');

    // 2. Launch sing-box.exe run -c <config>
    _winManualStop = false;
    _winExternalRunning = false;
    _winWatchTimer?.cancel();
    _winLastError = null;
    _handleStatusUpdate(const VpnStatus(state: VpnConnectionState.connecting));

    final exeDir = File(exePath).parent.path;
    final proc = await Process.start(
      exePath,
      ['run', '-c', configFile.path],
      workingDirectory: exeDir,
    );
    _winProcess = proc;

    final startedCompleter = Completer<void>();

    void handleLine(String rawLine) {
      final line = _stripAnsi(rawLine).trim();
      if (line.isEmpty) return;
      _log('[win-core] $line');
      final lower = line.toLowerCase();
      if (lower.contains('fatal') || lower.contains('error')) {
        _winLastError = line;
      }
      if (lower.contains('sing-box started') && !startedCompleter.isCompleted) {
        startedCompleter.complete();
      }
    }

    proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(
      handleLine,
      onError: (_) {},
    );
    proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(
      handleLine,
      onError: (_) {},
    );

    proc.exitCode.then((code) {
      if (_winProcess == proc) {
        _winProcess = null;
      }
      if (!startedCompleter.isCompleted) {
        startedCompleter.completeError(
          V2BoardApiException(
            _winLastError ??
                'sing-box dừng đột ngột (mã lỗi $code). Hãy chắc chắn app đang chạy với quyền Administrator.',
          ),
        );
      } else if (!_winManualStop) {
        _windowsExitIp = null;
        unawaited(_clearWindowsSystemProxy());
        _handleStatusUpdate(
          VpnStatus(
            state: VpnConnectionState.error,
            message: _winLastError ?? 'Kết nối VPN đã bị ngắt (code $code).',
          ),
        );
      } else {
        _windowsExitIp = null;
        _handleStatusUpdate(const VpnStatus(state: VpnConnectionState.disconnected));
      }
    });

    // Wait up to 6s for "sing-box started"
    try {
      await startedCompleter.future.timeout(
        const Duration(seconds: 6),
        onTimeout: () {
          if (_winProcess == null) {
            throw V2BoardApiException(
              _winLastError ?? 'Không thể khởi động sing-box trên Windows.',
            );
          }
        },
      );
      if (_winProcess != null) {
        final now = DateTime.now();
        _connectedAt = now;
        await _persistConnectedAt(now);
        _handleStatusUpdate(const VpnStatus(state: VpnConnectionState.connected));
        unawaited(_probeWindowsExitIp());
      }
    } catch (e) {
      await _stopWindowsProcess(forceKillAll: true, updateState: false);
      _handleStatusUpdate(
        VpnStatus(state: VpnConnectionState.error, message: e.toString()),
      );
      rethrow;
    }
  }

  Future<void> _stopWindowsProcess({
    bool forceKillAll = false,
    bool updateState = true,
  }) async {
    final proc = _winProcess;
    final hadExternal = _winExternalRunning;
    _winManualStop = true;
    _winProcess = null;
    _winExternalRunning = false;
    _windowsExitIp = null;
    _winWatchTimer?.cancel();

    if (proc != null) {
      try {
        proc.kill();
      } catch (_) {}
      try {
        await proc.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }

    // Kill any orphaned sing-box.exe (e.g., started by a previous window instance)
    if (forceKillAll || hadExternal || proc != null || await _isWindowsSingBoxRunning()) {
      try {
        await Process.run('taskkill', const ['/F', '/T', '/IM', 'sing-box.exe']);
        for (var i = 0; i < 10; i++) {
          if (!await _isWindowsSingBoxRunning()) break;
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      } catch (_) {}
    }

    // Always restore Windows System Proxy (ProxyEnable=0) so browsers never
    // get stuck pointing at a closed local proxy port!
    await _clearWindowsSystemProxy();

    await _persistConnectedAt(null);

    if (updateState) {
      _handleStatusUpdate(const VpnStatus(state: VpnConnectionState.disconnected));
    }
  }

  Future<void> logout() async {
    _stopAutoRefreshTimer();
    if (Platform.isWindows) {
      await _stopWindowsProcess();
    } else if (isConnected || isConnecting) {
      try {
        await _vpn.stop();
      } catch (_) {}
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAuthDataKey);
    await prefs.remove(_kSelectedNodeNameKey);

    _authData = null;
    _subscription = null;
    _servers = [];
    _selectedIndex = 0;
    _lastRefreshedAt = null;
    _errorMessage = null;
    notifyListeners();
  }

  Future<void> refreshSubscriptionAndServers({bool silent = false}) async {
    if (_authData == null || _authData!.isEmpty) return;

    _isRefreshing = true;
    if (!silent) _errorMessage = null;
    notifyListeners();

    try {
      final sub = await _api.getSubscribe(_authData!);
      _subscription = sub;

      if (sub.subscribeUrl.isNotEmpty) {
        final fetched = await _api.fetchServers(sub.subscribeUrl);
        final filtered = Platform.isWindows
            ? fetched
                .where((s) => s.protocol.toUpperCase() == 'TROJAN')
                .toList()
            : fetched;
        final prefs = await SharedPreferences.getInstance();
        final prevName =
            selectedServer?.name ?? prefs.getString(_kSelectedNodeNameKey);

        _servers = filtered;
        if (prevName != null && _servers.isNotEmpty) {
          final foundIdx = _servers.indexWhere((s) => s.name == prevName);
          _selectedIndex = foundIdx >= 0 ? foundIdx : 0;
        } else {
          _selectedIndex = 0;
        }
        final pinCount = _servers.where((s) => s.hasCertPin).length;
        _log(
          'Loaded ${_servers.length} Hiddify/sing-box servers (plan=${sub.planName}, pinned=$pinCount)',
        );
      } else {
        _servers = [];
        _selectedIndex = 0;
      }

      _lastRefreshedAt = DateTime.now();
      _errorMessage = null;
    } catch (e) {
      _errorMessage = e.toString();
      _log('Refresh error: $e');
      rethrow;
    } finally {
      _isRefreshing = false;
      notifyListeners();
    }
  }

  Future<void> selectServer(int index) async {
    if (index < 0 || index >= _servers.length) return;
    final wasConnected = isConnected;
    _selectedIndex = index;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSelectedNodeNameKey, _servers[index].name);

    if (wasConnected) {
      await disconnect();
      // Wait for tunnel to reach disconnected state before starting new config
      for (var i = 0; i < 20; i++) {
        if (_status.state == VpnConnectionState.disconnected ||
            _status.state == VpnConnectionState.error) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      await connect();
    }
  }

  Future<void> toggleConnection() async {
    if (isConnected || isConnecting) {
      await disconnect();
    } else {
      await connect();
    }
  }

  Future<void> connect() async {
    final node = selectedServer;
    if (node == null) {
      throw const V2BoardApiException(
        'Chưa có máy chủ VPN nào. Hãy kiểm tra gói dịch vụ hoặc bấm Làm mới.',
      );
    }
    if (_subscription != null && _subscription!.isExpired) {
      throw const V2BoardApiException(
        'Gói VPN của bạn đã hết hạn. Vui lòng gia hạn trên web vpn5g.online.',
      );
    }

    _isActionBusy = true;
    _errorMessage = null;
    notifyListeners();

    try {
      if (Platform.isWindows) {
        await _initVpnEngine();
        _log(
          'Connecting (Windows): ${node.name} [${node.protocol}] ${node.host}:${node.port} sni=${node.sni ?? '-'} pin=${node.hasCertPin}',
        );
        await _connectWindows(node);
        return;
      }

      await _initVpnEngine(force: !_engineReady);

      _log(
        'Connecting: ${node.name} [${node.protocol}] ${node.host}:${node.port} sni=${node.sni ?? '-'} pin=${node.hasCertPin}',
      );

      final configJson = SingBoxConfigBuilder.buildConfig(node);
      await _vpn.checkConfig(configJson);
      _log('sing-box config check OK');

      final granted = await _vpn.requestPermission();
      if (!granted) {
        throw const V2BoardApiException(
          'Bạn chưa cấp quyền VPN cho ứng dụng VPN5G.ONLINE.',
        );
      }

      await _vpn.start(
        config: configJson,
        name: '${AppConfig.appName} • ${node.name}',
      );
      _log('sing-box start requested');
    } on PlatformException catch (e) {
      final msg = e.message ?? e.code;
      _errorMessage = msg;
      _log('Connect PlatformException (${e.code}): $msg');
      throw V2BoardApiException(msg);
    } catch (e) {
      _errorMessage = e.toString();
      _log('Connect FAILED: $e');
      rethrow;
    } finally {
      _isActionBusy = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    _isActionBusy = true;
    notifyListeners();
    try {
      if (Platform.isWindows) {
        await _stopWindowsProcess();
        _log('Windows sing-box stopped');
      } else {
        await _vpn.stop();
        _log('Stop requested');
      }
    } catch (e) {
      _log('Disconnect error: $e');
    } finally {
      _isActionBusy = false;
      notifyListeners();
    }
  }

  Future<int> pingServer(int index) async {
    if (index < 0 || index >= _servers.length) return -1;
    final node = _servers[index];
    node.isPinging = true;
    notifyListeners();

    final delay = await _tcpPing(node.host, node.port);

    if (index < _servers.length && _servers[index].id == node.id) {
      _servers[index].pingMs = delay;
      _servers[index].isPinging = false;
      notifyListeners();
    }
    return delay;
  }

  Future<int> _tcpPing(String host, int port) async {
    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 4),
      );
      sw.stop();
      socket.destroy();
      return sw.elapsedMilliseconds > 0 ? sw.elapsedMilliseconds : 1;
    } catch (_) {
      return -1;
    }
  }

  Future<void> pingAllServers() async {
    if (_servers.isEmpty || _isPingingAll) return;
    _isPingingAll = true;
    notifyListeners();

    try {
      const batchSize = 6;
      for (var start = 0; start < _servers.length; start += batchSize) {
        final end = (start + batchSize > _servers.length)
            ? _servers.length
            : start + batchSize;
        final futures = <Future<int>>[];
        for (var i = start; i < end; i++) {
          futures.add(pingServer(i));
        }
        await Future.wait(futures);
      }
      final okCount = _servers.where((s) => (s.pingMs ?? -1) > 0).length;
      _log('Ping xong: $okCount/${_servers.length} máy chủ phản hồi');
    } finally {
      _isPingingAll = false;
      notifyListeners();
    }
  }

  Future<bool> selectFastestServer() async {
    if (_servers.isEmpty) return false;
    final hasAnyPing = _servers.any((s) => s.pingMs != null && s.pingMs! > 0);
    if (!hasAnyPing) {
      await pingAllServers();
    }

    int bestIdx = -1;
    int bestPing = 999999;
    for (var i = 0; i < _servers.length; i++) {
      final p = _servers[i].pingMs;
      if (p != null && p > 0 && p < bestPing) {
        bestPing = p;
        bestIdx = i;
      }
    }

    if (bestIdx >= 0) {
      await selectServer(bestIdx);
      return true;
    }
    return false;
  }

  Future<String> collectDiagnostics() async {
    final buf = StringBuffer();
    buf.writeln('=== VPN5G.ONLINE (HIDDIFY / SING-BOX CORE) ===');
    buf.writeln('Platform: ${Platform.operatingSystem}');
    buf.writeln('Core Version: $_coreVersion');
    if (Platform.isIOS) {
      buf.writeln('ID Source: $_idDetectSource');
      buf.writeln('App Bundle ID: $_runtimeBundleId');
      buf.writeln('Extension ID: $_runtimeExtensionId');
      buf.writeln('App Group: $_runtimeGroupId');
      buf.writeln('Cert AppGroups: $_provGroups');
      buf.writeln('Cert NetExt: $_provNetExt');
    }
    if (Platform.isWindows) {
      buf.writeln('Engine: Official sing-box.exe (Hiddify-style)');
      buf.writeln('Windows Mode: ${_windowsMode.name} (port ${SingBoxConfigBuilder.windowsMixedPort})');
      if (_windowsExitIp != null) buf.writeln('Verified Exit IP: $_windowsExitIp');
      buf.writeln(
        'Process PID: ${_winProcess?.pid ?? (_winExternalRunning ? "running (background)" : "stopped")}',
      );
      buf.writeln(
        'Status: ${_status.state.name}${_status.message != null ? " (${_status.message})" : ""}',
      );
    } else {
      try {
        final latest = await _vpn.getStatus();
        buf.writeln(
          'Native Status: ${latest.state.name}${latest.message != null ? " (${latest.message})" : ""}',
        );
      } catch (e) {
        buf.writeln('Native Status error: $e');
      }
    }
    final node = selectedServer;
    if (node != null) {
      buf.writeln(
        'Selected: ${node.name} [${node.protocol}] ${node.host}:${node.port} sni=${node.sni ?? '-'} certPin=${node.hasCertPin}',
      );
    }
    buf.writeln('');
    buf.writeln('--- App & Core Logs ---');
    for (final line in _debugLogs) {
      buf.writeln(line);
    }
    return buf.toString();
  }

  @override
  void dispose() {
    _winWatchTimer?.cancel();
    _statusSub?.cancel();
    _logSub?.cancel();
    _durationTimer?.cancel();
    _autoRefreshTimer?.cancel();
    super.dispose();
  }
}
