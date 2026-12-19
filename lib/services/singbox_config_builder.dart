import 'dart:convert';

import '../models/vpn_models.dart';

/// Builds a complete sing-box 1.14.x JSON configuration from a Hiddify/sing-box
/// server outbound, tuned for iOS NEPacketTunnelProvider & Android VpnService.
class SingBoxConfigBuilder {
  SingBoxConfigBuilder._();

  static String buildConfig(VpnServerNode node, {bool isWindows = false}) {
    final outbound = _sanitizeOutbound(node.singBoxOutbound);
    outbound['tag'] = 'proxy';

    final tunInbound = <String, dynamic>{
      'type': 'tun',
      'tag': 'tun-in',
      if (isWindows) 'interface_name': 'VPN5G',
      'address': <String>['172.19.0.1/30'],
      'auto_route': true,
      if (isWindows) 'strict_route': true,
      'stack': 'gvisor',
    };

    final config = <String, dynamic>{
      'log': <String, dynamic>{
        'level': 'info',
        'timestamp': true,
      },
      'dns': <String, dynamic>{
        'servers': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'tcp',
            'tag': 'dns-proxy',
            'server': '1.1.1.1',
            'detour': 'proxy',
          },
          <String, dynamic>{
            'type': 'udp',
            'tag': 'dns-direct',
            'server': '8.8.8.8',
          },
        ],
        'final': 'dns-proxy',
        'strategy': 'ipv4_only',
      },
      'inbounds': <Map<String, dynamic>>[tunInbound],
      'outbounds': <Map<String, dynamic>>[
        outbound,
        <String, dynamic>{
          'type': 'direct',
          'tag': 'direct',
        },
      ],
      'route': <String, dynamic>{
        'auto_detect_interface': true,
        'default_domain_resolver': 'dns-direct',
        'rules': <Map<String, dynamic>>[
          <String, dynamic>{'action': 'sniff'},
          <String, dynamic>{'protocol': 'dns', 'action': 'hijack-dns'},
          <String, dynamic>{'ip_is_private': true, 'outbound': 'direct'},
        ],
        'final': 'proxy',
      },
    };

    return jsonEncode(config);
  }

  static Map<String, dynamic> _sanitizeOutbound(Map<String, dynamic> raw) {
    final copy = _deepCopy(raw);

    // Ensure server_port is an integer
    if (copy['server_port'] is String) {
      copy['server_port'] = int.tryParse(copy['server_port'] as String) ?? 443;
    }

    // Sanitize TLS block
    final tls = copy['tls'];
    if (tls is Map<String, dynamic>) {
      final sni = tls['server_name']?.toString().trim() ?? '';
      if (sni.isEmpty) {
        tls.remove('server_name');
      } else {
        tls['server_name'] = sni;
      }

      final pins = tls['certificate_public_key_sha256'];
      if (pins is List) {
        final cleaned = pins
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (cleaned.isEmpty) {
          tls.remove('certificate_public_key_sha256');
        } else {
          tls['certificate_public_key_sha256'] = cleaned;
          tls['insecure'] = false;
        }
      } else if (pins is String) {
        if (pins.trim().isEmpty) {
          tls.remove('certificate_public_key_sha256');
        } else {
          tls['certificate_public_key_sha256'] = [pins.trim()];
          tls['insecure'] = false;
        }
      }
    }

    // Sanitize transport block
    final transport = copy['transport'];
    if (transport is Map<String, dynamic>) {
      if (transport.isEmpty) {
        copy.remove('transport');
      } else {
        final headers = transport['headers'];
        if (headers is Map && headers.isEmpty) {
          transport.remove('headers');
        }
      }
    }

    return copy;
  }

  static Map<String, dynamic> _deepCopy(Map<String, dynamic> src) {
    final out = <String, dynamic>{};
    src.forEach((k, v) {
      if (v is Map) {
        out[k] = _deepCopy(Map<String, dynamic>.from(v));
      } else if (v is List) {
        out[k] = v
            .map((e) => e is Map ? _deepCopy(Map<String, dynamic>.from(e)) : e)
            .toList();
      } else {
        out[k] = v;
      }
    });
    return out;
  }
}
