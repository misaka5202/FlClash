/// Outbound proxy types accepted by this baseline's mihomo adapter parser.
///
/// The 0.8.94 tree has no schema/form layer: profiles are edited as YAML, so
/// this list is the single source of truth for proxy type validation.
const customProxyTypes = [
  'ss',
  'ssr',
  'socks5',
  'http',
  'vmess',
  'vless',
  'snell',
  'trojan',
  'hysteria',
  'hysteria2',
  'wireguard',
  'tuic',
  'gost-relay',
  'direct',
  'dns',
  'reject',
  'ssh',
  'mieru',
  'anytls',
  'sudoku',
  'masque',
  'trusttunnel',
  'openvpn',
  'tailscale',
  'turn',
];

/// Fields of a `type: turn` outbound, in the order written to YAML.
const turnProxyFields = [
  'name',
  'type',
  'server',
  'port',
  'username',
  'password',
  'udp',
];

/// The fields a `type: turn` outbound cannot omit.
const turnProxyRequiredFields = {'name', 'type', 'server', 'port'};

/// Builds a mihomo-compatible `type: turn` outbound entry.
Map<String, Object> buildTurnProxy({
  required String name,
  required String server,
  required Object port,
  String username = '',
  String password = '',
  bool udp = true,
}) {
  return {
    'name': name,
    'type': 'turn',
    'server': server,
    'port': port,
    'username': username,
    'password': password,
    'udp': udp,
  };
}

/// Coerces hand-written YAML values to the types the TURN adapter expects.
void normalizeTurnProxies(Map rawConfig) {
  final proxies = rawConfig['proxies'];
  if (proxies is! List) {
    return;
  }
  for (final proxy in proxies) {
    if (proxy is! Map || proxy['type'] != 'turn') {
      continue;
    }
    final port = proxy['port'];
    if (port is String) {
      proxy['port'] = int.tryParse(port) ?? port;
    }
    final udp = proxy['udp'];
    if (udp is String) {
      proxy['udp'] = udp.toLowerCase() == 'true';
    }
  }
}
