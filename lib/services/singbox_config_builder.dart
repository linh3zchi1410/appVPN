import 'dart:convert';

import '../models/vpn_models.dart';

/// Windows VPN routing mode — mirrors Hiddify Desktop (System Proxy vs TUN).
enum WindowsVpnMode {
  /// Default on Windows (same as Hiddify): HTTP/SOCKS5 mixed inbound on
  /// 127.0.0.1:12334 with Windows System Proxy enabled. Fastest & most reliable.
  systemProxy,

  /// Full-device Wintun TUN adapter + local mixed inbound side-by-side.
  /// Routes games, Discord, and apps that ignore System Proxy.
  tun,
}

/// Builds a complete sing-box 1.14.x JSON configuration from a Hiddify/sing-box
/// server outbound, tuned for iOS NEPacketTunnelProvider, Android VpnService,
/// and Windows (Hiddify-style System Proxy & TUN).
class SingBoxConfigBuilder {
  SingBoxConfigBuilder._();

  static const int windowsMixedPort = 12334;

  static String buildConfig(
    VpnServerNode node, {
    bool isWindows = false,
    WindowsVpnMode windowsMode = WindowsVpnMode.systemProxy,
  }) {
    final outbound = _sanitizeOutbound(node.singBoxOutbound);
    outbound['tag'] = 'proxy';

    if (isWindows) {
      return _buildWindowsConfig(outbound, windowsMode);
    }

    // iOS & Android (sing_box_flutter / libbox 1.14.4)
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
      'inbounds': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'tun',
          'tag': 'tun-in',
          'address': <String>['172.19.0.1/30'],
          'auto_route': true,
          'stack': 'gvisor',
        },
      ],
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

  /// Hiddify-style Windows sing-box 1.14.9 configuration.
  static String _buildWindowsConfig(
    Map<String, dynamic> proxyOutbound,
    WindowsVpnMode mode,
  ) {
    final inbounds = <Map<String, dynamic>>[];

    if (mode == WindowsVpnMode.tun) {
      inbounds.add(<String, dynamic>{
        'type': 'tun',
        'tag': 'tun-in',
        'interface_name': 'VPN5G',
        'address': <String>['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
        'mtu': 9000,
        'auto_route': true,
        'strict_route': true,
        'stack': 'gvisor',
      });
    }

    // Always run Hiddify's mixed HTTP/SOCKS5 inbound on 127.0.0.1:12334.
    // In System Proxy mode it configures Windows System Proxy automatically;
    // in TUN mode it stays available locally without conflicting with TUN.
    inbounds.add(<String, dynamic>{
      'type': 'mixed',
      'tag': 'mixed-in',
      'listen': '127.0.0.1',
      'listen_port': windowsMixedPort,
      'set_system_proxy': mode == WindowsVpnMode.systemProxy,
    });

    final config = <String, dynamic>{
      'log': <String, dynamic>{
        'level': 'info',
        'timestamp': true,
      },
      'dns': <String, dynamic>{
        'servers': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'https',
            'tag': 'dns-proxy',
            'server': '1.1.1.1',
            'detour': 'proxy',
          },
          <String, dynamic>{
            'type': 'local',
            'tag': 'dns-direct',
          },
        ],
        'final': 'dns-proxy',
        'strategy': 'ipv4_only',
      },
      'inbounds': inbounds,
      'outbounds': <Map<String, dynamic>>[
        proxyOutbound,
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
          <String, dynamic>{
            'ip_cidr': <String>['1.1.1.1/32', '8.8.8.8/32'],
            'outbound': 'proxy',
          },
          <String, dynamic>{'ip_is_private': true, 'outbound': 'direct'},
        ],
        'final': 'proxy',
      },
    };

    return jsonEncode(config);
  }

  static Map<String, dynamic> _sanitizeOutbound(Map<String, dynamic> raw) {
    final copy = _deepCopy(raw);

    if (copy['server_port'] is String) {
      copy['server_port'] = int.tryParse(copy['server_port'] as String) ?? 443;
    }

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
