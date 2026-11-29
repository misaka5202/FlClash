import 'package:fl_clash/common/proxy_types.dart';
import 'package:test/test.dart';

void main() {
  group('turn proxy schema', () {
    test('registers turn with its required fields', () {
      expect(customProxyTypes, contains('turn'));
      expect(
        turnProxyFields,
        containsAll(['server', 'port', 'username', 'password', 'udp']),
      );
      expect(turnProxyRequiredFields, containsAll(['server', 'port']));
    });

    test('builds a mihomo-compatible turn entry', () {
      final proxy = buildTurnProxy(
        name: 'turn-demo',
        server: 'turn.example.com',
        port: 3478,
        username: 'user',
        password: 'pass',
        udp: false,
      );

      expect(proxy['type'], 'turn');
      expect(proxy['server'], 'turn.example.com');
      expect(proxy['port'], 3478);
      expect(proxy['username'], 'user');
      expect(proxy['password'], 'pass');
      expect(proxy['udp'], isFalse);
    });
  });

  group('normalizeTurnProxies', () {
    test('coerces hand-written port and udp values', () {
      final rawConfig = <String, Object?>{
        'proxies': [
          <String, Object?>{
            'name': 'turn-demo',
            'type': 'turn',
            'server': 'turn.example.com',
            'port': '3478',
            'udp': 'true',
          },
        ],
      };

      normalizeTurnProxies(rawConfig);

      final proxy = (rawConfig['proxies'] as List).first as Map;
      expect(proxy['port'], 3478);
      expect(proxy['udp'], isTrue);
    });

    test('leaves other proxy types untouched', () {
      final socks = <String, Object?>{
        'name': 'socks-demo',
        'type': 'socks5',
        'port': '1080',
        'udp': 'true',
      };
      final rawConfig = <String, Object?>{
        'proxies': [socks],
      };

      normalizeTurnProxies(rawConfig);

      expect(socks['port'], '1080');
      expect(socks['udp'], 'true');
    });
  });
}
