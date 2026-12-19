class UserSubscription {
  final String email;
  final int? planId;
  final String planName;
  final int? expiredAt; // Unix seconds, null = lifetime
  final int uploadBytes;
  final int downloadBytes;
  final int transferEnableBytes;
  final int? deviceLimit;
  final int aliveIp;
  final String? dnameSni;
  final String subscribeUrl;
  final int? resetDay;
  final String? avatarUrl;

  const UserSubscription({
    required this.email,
    required this.planId,
    required this.planName,
    required this.expiredAt,
    required this.uploadBytes,
    required this.downloadBytes,
    required this.transferEnableBytes,
    required this.deviceLimit,
    required this.aliveIp,
    required this.dnameSni,
    required this.subscribeUrl,
    required this.resetDay,
    required this.avatarUrl,
  });

  int get usedBytes => uploadBytes + downloadBytes;

  int get remainingBytes {
    final diff = transferEnableBytes - usedBytes;
    return diff > 0 ? diff : 0;
  }

  double get usedRatio {
    if (transferEnableBytes <= 0) return 0;
    final ratio = usedBytes / transferEnableBytes;
    return ratio.clamp(0.0, 1.0);
  }

  bool get hasPlan => planId != null && planId! > 0;

  bool get isExpired {
    if (expiredAt == null || expiredAt! <= 0) return false;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return expiredAt! < nowSec;
  }

  int? get daysRemaining {
    if (expiredAt == null || expiredAt! <= 0) return null;
    final expiry = DateTime.fromMillisecondsSinceEpoch(expiredAt! * 1000);
    return expiry.difference(DateTime.now()).inDays;
  }

  factory UserSubscription.fromJson(Map<String, dynamic> json) {
    final plan = json['plan'];
    final planName = (plan is Map && plan['name'] != null)
        ? plan['name'].toString()
        : (json['plan_id'] != null && json['plan_id'] != 0
            ? 'Gói VPN #${json['plan_id']}'
            : 'Chưa đăng ký gói');

    int parseInt(dynamic v) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v) ?? 0;
      return 0;
    }

    int? parseNullableInt(dynamic v) {
      if (v == null) return null;
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    return UserSubscription(
      email: (json['email'] ?? '').toString(),
      planId: parseNullableInt(json['plan_id']),
      planName: planName,
      expiredAt: parseNullableInt(json['expired_at']),
      uploadBytes: parseInt(json['u']),
      downloadBytes: parseInt(json['d']),
      transferEnableBytes: parseInt(json['transfer_enable']),
      deviceLimit: parseNullableInt(json['device_limit']),
      aliveIp: parseInt(json['alive_ip']),
      dnameSni: json['dname_sni']?.toString(),
      subscribeUrl: (json['subscribe_url'] ?? '').toString(),
      resetDay: parseNullableInt(json['reset_day']),
      avatarUrl: json['avatar_url']?.toString(),
    );
  }
}

class VpnServerNode {
  final String id;
  final String name;
  final String protocol; // TROJAN, VMESS, VLESS, SS, HYSTERIA, HY2
  final String host;
  final int port;
  final Map<String, dynamic> singBoxOutbound;
  final bool hasCertPin;
  final String? sni;

  /// Null = not tested yet, -1 = timeout/error, >0 = latency in ms
  int? pingMs;
  bool isPinging;

  VpnServerNode({
    required this.id,
    required this.name,
    required this.protocol,
    required this.host,
    required this.port,
    required this.singBoxOutbound,
    required this.hasCertPin,
    this.sni,
    this.pingMs,
    this.isPinging = false,
  });
}
