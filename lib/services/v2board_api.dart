import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../models/vpn_models.dart';

class V2BoardApiException implements Exception {
  final String message;
  final int? statusCode;

  const V2BoardApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class V2BoardApi {
  final http.Client _client;

  V2BoardApi({http.Client? client}) : _client = client ?? http.Client();

  Map<String, String> _jsonHeaders({String? authData}) {
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'User-Agent': 'VPN5G-App/2.0 (Hiddify/sing-box)',
    };
    if (authData != null && authData.isNotEmpty) {
      headers['Authorization'] = authData;
    }
    return headers;
  }

  /// Login via V2Board API: POST /api/v1/passport/auth/login
  /// Returns `auth_data` token used in Authorization header.
  Future<String> login({
    required String email,
    required String password,
  }) async {
    final uri = Uri.parse('${AppConfig.baseUrl}/api/v1/passport/auth/login');
    final resp = await _client
        .post(
          uri,
          headers: _jsonHeaders(),
          body: jsonEncode({
            'email': email.trim(),
            'password': password,
          }),
        )
        .timeout(const Duration(seconds: 20));

    final body = _decodeJson(resp);
    if (resp.statusCode != 200) {
      throw V2BoardApiException(
        _extractError(body, 'Đăng nhập thất bại (HTTP ${resp.statusCode})'),
        statusCode: resp.statusCode,
      );
    }

    final data = body['data'];
    if (data is Map && data['auth_data'] != null) {
      return data['auth_data'].toString();
    }
    throw const V2BoardApiException(
      'Máy chủ không trả về phiên đăng nhập hợp lệ.',
    );
  }

  /// Fetch user subscription, plan info, expiry date, traffic, SNI, subscribe_url
  Future<UserSubscription> getSubscribe(String authData) async {
    final uri = Uri.parse('${AppConfig.baseUrl}/api/v1/user/getSubscribe');
    final resp = await _client
        .get(uri, headers: _jsonHeaders(authData: authData))
        .timeout(const Duration(seconds: 20));

    final body = _decodeJson(resp);
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw const V2BoardApiException(
        'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
        statusCode: 401,
      );
    }
    if (resp.statusCode != 200) {
      throw V2BoardApiException(
        _extractError(body, 'Không thể tải thông tin gói VPN.'),
        statusCode: resp.statusCode,
      );
    }

    final data = body['data'];
    if (data is Map<String, dynamic>) {
      return UserSubscription.fromJson(data);
    }
    if (data is Map) {
      return UserSubscription.fromJson(Map<String, dynamic>.from(data));
    }
    throw const V2BoardApiException('Dữ liệu gói dịch vụ không hợp lệ.');
  }

  /// Fetch server list using the V2Board Hiddify/sing-box endpoint (`flag=hiddify`).
  /// Falls back to Base64 `flag=general` links if JSON outbounds are unavailable.
  Future<List<VpnServerNode>> fetchServers(String subscribeUrl) async {
    if (subscribeUrl.trim().isEmpty) return [];

    // 1. Primary: Hiddify / sing-box JSON outbounds (includes cert pins & custom SNI)
    final hiddifyUri = _appendFlag(subscribeUrl, 'hiddify');
    final resp = await _client
        .get(
          hiddifyUri,
          headers: const {
            'User-Agent': 'HiddifyNext/2.5.7 (ios)',
            'Accept': 'application/json, text/plain, */*',
          },
        )
        .timeout(const Duration(seconds: 25));

    if (resp.statusCode != 200) {
      throw V2BoardApiException(
        'Không thể tải danh sách máy chủ (HTTP ${resp.statusCode}).',
        statusCode: resp.statusCode,
      );
    }

    final raw = resp.body.trim();
    if (raw.isEmpty) return [];

    if (raw.startsWith('{') || raw.startsWith('[')) {
      final parsed = _parseSingBoxOutbounds(raw);
      if (parsed.isNotEmpty) return parsed;
    }

    // 2. Fallback: Base64 or plain vmess:// / trojan:// links
    return _parseLegacyLinks(raw);
  }

  Uri _appendFlag(String url, String flag) {
    final uri = Uri.parse(url);
    final query = Map<String, String>.from(uri.queryParameters);
    query['flag'] = flag;
    return uri.replace(queryParameters: query);
  }

  List<VpnServerNode> _parseSingBoxOutbounds(String rawJson) {
    final decoded = jsonDecode(rawJson);
    List<dynamic> rawOutbounds = const [];
    if (decoded is Map && decoded['outbounds'] is List) {
      rawOutbounds = decoded['outbounds'] as List<dynamic>;
    } else if (decoded is List) {
      rawOutbounds = decoded;
    }

    const supportedTypes = {
      'trojan',
      'vmess',
      'vless',
      'shadowsocks',
      'hysteria',
      'hysteria2',
    };

    final allNodes = <VpnServerNode>[];
    final realNodes = <VpnServerNode>[];

    for (var i = 0; i < rawOutbounds.length; i++) {
      final item = rawOutbounds[i];
      if (item is! Map) continue;
      final outbound = _deepCopyMap(item);
      final type = (outbound['type'] ?? '').toString().toLowerCase();
      if (!supportedTypes.contains(type)) continue;

      final host = (outbound['server'] ?? '').toString().trim();
      final portRaw = outbound['server_port'];
      final port = portRaw is int
          ? portRaw
          : int.tryParse(portRaw?.toString() ?? '') ?? 443;
      if (host.isEmpty || port <= 0) continue;

      final tag = (outbound['tag'] ?? 'Server ${i + 1}').toString().trim();
      String? sni;
      bool hasPin = false;
      final tls = outbound['tls'];
      if (tls is Map) {
        final serverName = tls['server_name']?.toString().trim();
        if (serverName != null && serverName.isNotEmpty) {
          sni = serverName;
        }
        final pins = tls['certificate_public_key_sha256'];
        if (pins is List && pins.isNotEmpty) {
          hasPin = true;
        } else if (pins is String && pins.trim().isNotEmpty) {
          hasPin = true;
        }
      }

      final node = VpnServerNode(
        id: 'sb_${i}_${host}_$port',
        name: tag.isEmpty ? 'VPN5G #${i + 1}' : tag,
        protocol: _formatProtocol(type),
        host: host,
        port: port,
        singBoxOutbound: outbound,
        hasCertPin: hasPin,
        sni: sni,
      );

      allNodes.add(node);
      if (!_isInfoBannerNode(node.name)) {
        realNodes.add(node);
      }
    }

    return realNodes.isNotEmpty ? realNodes : allNodes;
  }

  List<VpnServerNode> _parseLegacyLinks(String raw) {
    final decodedText = _tryBase64Decode(raw) ?? raw;
    final lines = decodedText
        .split(RegExp(r'[\r\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final allNodes = <VpnServerNode>[];
    final realNodes = <VpnServerNode>[];

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      VpnServerNode? node;
      if (line.startsWith('trojan://')) {
        node = _parseTrojanLink(line, i);
      } else if (line.startsWith('vmess://')) {
        node = _parseVmessLink(line, i);
      }
      if (node == null) continue;
      allNodes.add(node);
      if (!_isInfoBannerNode(node.name)) {
        realNodes.add(node);
      }
    }
    return realNodes.isNotEmpty ? realNodes : allNodes;
  }

  VpnServerNode? _parseTrojanLink(String link, int index) {
    try {
      final uri = Uri.parse(link);
      final host = uri.host.trim();
      final port = uri.port > 0 ? uri.port : 443;
      final password = Uri.decodeComponent(uri.userInfo);
      if (host.isEmpty || password.isEmpty) return null;

      final name = uri.fragment.isNotEmpty
          ? Uri.decodeComponent(uri.fragment)
          : 'Trojan #${index + 1}';
      final q = uri.queryParameters;
      final sni = (q['sni'] ?? q['peer'] ?? '').trim();
      final allowInsecure = q['allowInsecure'] == '1' || q['insecure'] == '1';

      final tls = <String, dynamic>{
        'enabled': true,
        'insecure': allowInsecure,
        if (sni.isNotEmpty) 'server_name': sni,
      };

      final outbound = <String, dynamic>{
        'type': 'trojan',
        'tag': name,
        'server': host,
        'server_port': port,
        'password': password,
        'tls': tls,
      };

      final netType = (q['type'] ?? '').toLowerCase();
      if (netType == 'ws') {
        final wsHost = (q['host'] ?? sni).trim();
        final wsPath = (q['path'] ?? '/').trim();
        outbound['transport'] = <String, dynamic>{
          'type': 'ws',
          if (wsPath.isNotEmpty) 'path': wsPath,
          if (wsHost.isNotEmpty) 'headers': {'Host': wsHost},
        };
      } else if (netType == 'grpc') {
        final svc = (q['serviceName'] ?? '').trim();
        outbound['transport'] = <String, dynamic>{
          'type': 'grpc',
          if (svc.isNotEmpty) 'service_name': svc,
        };
      }

      return VpnServerNode(
        id: 'tj_${index}_${host}_$port',
        name: name,
        protocol: 'TROJAN',
        host: host,
        port: port,
        singBoxOutbound: outbound,
        hasCertPin: false,
        sni: sni.isNotEmpty ? sni : null,
      );
    } catch (_) {
      return null;
    }
  }

  VpnServerNode? _parseVmessLink(String link, int index) {
    try {
      final payload = _tryBase64Decode(link.substring(8));
      if (payload == null) return null;
      final map = jsonDecode(payload);
      if (map is! Map) return null;

      final host = (map['add'] ?? '').toString().trim();
      final port = int.tryParse((map['port'] ?? '443').toString()) ?? 443;
      final uuid = (map['id'] ?? '').toString().trim();
      if (host.isEmpty || uuid.isEmpty) return null;

      final name = (map['ps'] ?? 'VMess #${index + 1}').toString().trim();
      final sni = (map['sni'] ?? map['host'] ?? '').toString().trim();
      final tlsOn = (map['tls'] ?? '').toString().toLowerCase() == 'tls';
      final net = (map['net'] ?? 'tcp').toString().toLowerCase();
      final path = (map['path'] ?? '').toString().trim();
      final wsHost = (map['host'] ?? sni).toString().trim();
      final alterId = int.tryParse((map['aid'] ?? '0').toString()) ?? 0;

      final outbound = <String, dynamic>{
        'type': 'vmess',
        'tag': name,
        'server': host,
        'server_port': port,
        'uuid': uuid,
        'security': (map['scy'] ?? 'auto').toString(),
        'alter_id': alterId,
      };

      if (tlsOn) {
        outbound['tls'] = <String, dynamic>{
          'enabled': true,
          'insecure': true,
          if (sni.isNotEmpty) 'server_name': sni,
        };
      }

      if (net == 'ws') {
        outbound['transport'] = <String, dynamic>{
          'type': 'ws',
          if (path.isNotEmpty) 'path': path,
          if (wsHost.isNotEmpty) 'headers': {'Host': wsHost},
        };
      } else if (net == 'grpc') {
        outbound['transport'] = <String, dynamic>{
          'type': 'grpc',
          if (path.isNotEmpty) 'service_name': path,
        };
      } else if (net == 'tcp' && (map['type'] ?? '').toString() == 'http') {
        outbound['transport'] = <String, dynamic>{
          'type': 'http',
          if (wsHost.isNotEmpty) 'host': [wsHost],
          if (path.isNotEmpty) 'path': path,
        };
      }

      return VpnServerNode(
        id: 'vm_${index}_${host}_$port',
        name: name,
        protocol: 'VMESS',
        host: host,
        port: port,
        singBoxOutbound: outbound,
        hasCertPin: false,
        sni: sni.isNotEmpty ? sni : null,
      );
    } catch (_) {
      return null;
    }
  }

  String _formatProtocol(String type) {
    switch (type) {
      case 'trojan':
        return 'TROJAN';
      case 'vmess':
        return 'VMESS';
      case 'vless':
        return 'VLESS';
      case 'shadowsocks':
        return 'SS';
      case 'hysteria':
        return 'HY1';
      case 'hysteria2':
        return 'HY2';
      default:
        return type.toUpperCase();
    }
  }

  /// V2Board ClientController::setSubscribeInfoToServers prepends an info row
  /// like "💌 Data Còn Lại ：999 GB". Filter it out from selectable nodes.
  bool _isInfoBannerNode(String name) {
    final lower = name.toLowerCase();
    return lower.contains('data còn lại') ||
        lower.contains('còn lại') ||
        lower.contains('hạn dùng') ||
        lower.contains('hết hạn') ||
        lower.contains('expire') ||
        lower.contains('traffic') ||
        name.startsWith('💌');
  }

  Map<String, dynamic> _deepCopyMap(Map<dynamic, dynamic> src) {
    final result = <String, dynamic>{};
    src.forEach((key, value) {
      final k = key.toString();
      if (value is Map) {
        result[k] = _deepCopyMap(value);
      } else if (value is List) {
        result[k] = value.map((e) => e is Map ? _deepCopyMap(e) : e).toList();
      } else {
        result[k] = value;
      }
    });
    return result;
  }

  String? _tryBase64Decode(String input) {
    final cleaned = input.replaceAll(RegExp(r'\s+'), '');
    if (cleaned.isEmpty) return null;
    try {
      final normalized = base64.normalize(cleaned);
      return utf8.decode(base64Decode(normalized), allowMalformed: true);
    } catch (_) {
      try {
        final urlSafe = cleaned.replaceAll('-', '+').replaceAll('_', '/');
        final normalized = base64.normalize(urlSafe);
        return utf8.decode(base64Decode(normalized), allowMalformed: true);
      } catch (_) {
        return null;
      }
    }
  }

  Map<String, dynamic> _decodeJson(http.Response resp) {
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {'message': resp.body};
    } catch (_) {
      return {'message': resp.body};
    }
  }

  String _extractError(Map<String, dynamic> body, String fallback) {
    if (body['message'] != null && body['message'].toString().trim().isNotEmpty) {
      return body['message'].toString();
    }
    if (body['errors'] is Map) {
      final errors = body['errors'] as Map;
      for (final value in errors.values) {
        if (value is List && value.isNotEmpty) {
          return value.first.toString();
        }
        if (value != null) return value.toString();
      }
    }
    return fallback;
  }
}
