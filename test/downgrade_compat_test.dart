import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:fl_clash/common/downgrade_compat.dart';
import 'package:fl_clash/database/database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, Object?> newerConfig() {
    return <String, Object?>{
      'version': 1,
      'windowGeometry': <String, Object?>{'width': 800.0, 'height': 600.0},
      'hotKeyActions': <Object?>[
        <String, Object?>{
          'action': 'mode',
          'key': 49,
          'modifiers': <Object?>['control', 'unknownModifier'],
        },
        <String, Object?>{
          'action': 'ruleMode',
          'key': 50,
          'modifiers': <Object?>['shift'],
        },
        <String, Object?>{'action': 'start'},
      ],
      'acceptedDisclaimerVersion': 2,
      'bypassPrivateRoute': true,
      'upgradeVersion': '0.8.95',
      'appSettingProps': <String, Object?>{
        'tabAnimation': 'fade',
        'userAgents': <Object?>[
          <String, Object?>{'preset': true, 'value': 'preset-ua'},
          <String, Object?>{'custom': true, 'value': 'my-ua'},
        ],
      },
      'networkProps': <String, Object?>{'systemProxy': true},
      'themeProps': <String, Object?>{'colorStyle': 'monochrome'},
      'proxiesStyleProps': <String, Object?>{
        'iconStyle': 'filled',
        'cardType': 'loose',
      },
      'patchClashConfig': <String, Object?>{
        'test-url': 'https://example.com/test',
        'dnsOverrideKeys': <Object?>['nameserver'],
      },
      'clash_config': '{}',
    };
  }

  test('detects newer config and stays quiet on legacy config', () {
    expect(isNewerConfigMap(newerConfig()), isTrue);
    expect(
      isNewerConfigMap(<String, Object?>{
        'windowProps': <String, Object?>{'width': 1.0},
        'proxiesStyleProps': <String, Object?>{'iconStyle': 'standard'},
        'hotKeyActions': <Object?>[
          <String, Object?>{'action': 'start'},
        ],
      }),
      isFalse,
    );
  });

  test('maps every documented config field', () {
    final result = adaptConfigMap(newerConfig());
    expect(result.containsKey('windowGeometry'), isFalse);
    expect((result['windowProps'] as Map)['width'], 800.0);
    expect(result['overrideDns'], isTrue);

    final app = result['appSettingProps'] as Map<String, Object?>;
    expect(app['testUrl'], 'https://example.com/test');
    expect(app['isAnimateToPage'], isTrue);
    expect(app['disclaimerAccepted'], isTrue);
    expect(app['customUserAgent'], 'my-ua');
    expect(app.containsKey('tabAnimation'), isFalse);
    expect(app.containsKey('userAgents'), isFalse);

    final network = result['networkProps'] as Map<String, Object?>;
    expect(network['routeMode'], 'bypassPrivate');
    expect((result['themeProps'] as Map)['schemeVariant'], 'monochrome');

    final style = result['proxiesStyleProps'] as Map<String, Object?>;
    expect(style['iconStyle'], 'standard');
    expect(style['cardType'], 'expand');

    final hotKeys = result['hotKeyActions'] as List;
    expect(hotKeys.length, 2);
    expect((hotKeys.first as Map)['modifiers'], <String>['control']);

    for (final key in const [
      'upgradeVersion',
      'acceptedDisclaimerVersion',
      'bypassPrivateRoute',
    ]) {
      expect(result.containsKey(key), isFalse);
    }
  });

  test('maps remaining enum variants and defaults', () {
    expect(mapLegacyIconStyle('plain'), 'icon');
    expect(mapLegacyIconStyle('hidden'), 'none');
    expect(mapLegacyCardType('standard'), 'shrink');
    expect(mapLegacyCardType('compact'), 'shrink');
    expect(deriveOverrideDns(<Object?>[]), isFalse);
    expect(deriveOverrideDns(false), isFalse);
    expect(extractCustomUserAgent(null), '');

    final result = adaptConfigMap(<String, Object?>{
      'patchClashConfig': <String, Object?>{},
      'themeProps': <String, Object?>{'colorStyle': 'fidelity'},
      'proxiesStyleProps': <String, Object?>{
        'iconStyle': 'hidden',
        'cardType': 'compact',
      },
      'networkProps': <String, Object?>{},
      'appSettingProps': <String, Object?>{},
    });
    expect((result['themeProps'] as Map)['schemeVariant'], 'tonalSpot');
    expect((result['networkProps'] as Map)['routeMode'], 'config');
    expect(result['overrideDns'], isFalse);
    expect((result['proxiesStyleProps'] as Map)['iconStyle'], 'none');
    expect((result['proxiesStyleProps'] as Map)['cardType'], 'shrink');
    expect(isNewerConfigMap(result), isFalse);
  });

  test('reads sqlite user_version from file header', () async {
    final file = File(
      '${Directory.systemTemp.path}/downgrade_compat_header_test.sqlite',
    );
    final header = Uint8List(64);
    ByteData.sublistView(header).setUint32(60, 26, Endian.big);
    await file.writeAsBytes(header);
    addTearDown(() async {
      if (await file.exists()) await file.delete();
    });
    expect(await readDatabaseUserVersion(file), 26);
  });

  test(
    'drift bootstraps v2 schema and tolerates higher user_version',
    () async {
      final dbFile = File(
        '${Directory.systemTemp.path}/downgrade_compat_db_test.sqlite',
      );
      addTearDown(() async {
        if (await dbFile.exists()) await dbFile.delete();
      });
      final bootstrap = Database(NativeDatabase(dbFile));
      await bootstrap.customSelect('SELECT 1').get();
      final tables = await bootstrap
          .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
          .get();
      final names = tables.map((row) => row.data['name'] as String).toSet();
      expect(
        names,
        containsAll(<String>[
          'profiles',
          'scripts',
          'rules',
          'profile_rule_mapping',
          'proxy_groups',
          'icon_records',
        ]),
      );
      await bootstrap.customStatement('PRAGMA user_version = 26');
      await bootstrap.close();

      final reopened = Database(NativeDatabase(dbFile));
      await reopened.customSelect('SELECT 1').get();
      await reopened.close();
    },
  );

  test('rewrites simulated v26 database into legacy schema', () async {
    final dir = Directory.systemTemp;
    final sourceFile = File('${dir.path}/downgrade_compat_v26.sqlite');
    final targetFile = File('${dir.path}/downgrade_compat_v2.sqlite');
    addTearDown(() async {
      if (await sourceFile.exists()) await sourceFile.delete();
      if (await targetFile.exists()) await targetFile.delete();
    });

    final source = Database(NativeDatabase(sourceFile));
    await source.customSelect('SELECT 1').get();
    for (final statement in const [
      'ALTER TABLE profiles ADD COLUMN extend_type TEXT',
      'ALTER TABLE profiles ADD COLUMN type TEXT',
      'ALTER TABLE scripts ADD COLUMN url TEXT',
      'ALTER TABLE scripts ADD COLUMN "order" TEXT',
      'ALTER TABLE proxy_groups ADD COLUMN definition TEXT',
      'ALTER TABLE rules ADD COLUMN profile_id INTEGER',
      'ALTER TABLE rules ADD COLUMN "order" TEXT',
      'CREATE TABLE disabled_rules (profile_id INTEGER, rule_id INTEGER)',
      "INSERT INTO profiles "
          "(id, label, url, overwrite_type, auto_update_duration_millis, "
          "auto_update, selected_map, unfold_set, extend_type, type) "
          "VALUES (1, 'sub', 'https://x', 'standard', 0, 0, '{}', '[]', "
          "'script', 'url')",
      "INSERT INTO rules (id, rule_action, content, profile_id, \"order\") "
          "VALUES (10, 'DOMAIN', 'example.com', 1, 'a')",
      "INSERT INTO rules (id, rule_action, content) VALUES (20, 'DOMAIN', 'x')",
      "INSERT INTO disabled_rules (profile_id, rule_id) VALUES (1, 20)",
      "INSERT INTO scripts (id, label, last_update_time, url, \"order\") "
          "VALUES (1, 'js', 0, 'https://x', 'c')",
      "INSERT INTO proxy_groups (id, profile_id, name, type, proxies, use, "
          'definition, "order") VALUES '
          "(1, 1, 'g', 'selector', '[\"a\"]', '[]', "
          "'{\"url\":\"http://h\",\"interval\":60,\"lazy\":true,"
          "\"max-failed-times\":2}', 'b')",
      'PRAGMA user_version = 26',
    ]) {
      await source.customStatement(statement);
    }
    await source.close();

    await rewriteDatabaseFiles(targetFile, sourceFile);

    final target = Database(NativeDatabase(targetFile));
    final profiles = await target.customSelect('SELECT * FROM profiles').get();
    expect(profiles.single.data['overwrite_type'], 'script');
    final rules = await target.customSelect('SELECT * FROM rules').get();
    expect(rules.length, 2);
    final links = await target
        .customSelect('SELECT * FROM profile_rule_mapping ORDER BY rule_id')
        .get();
    expect(links.length, 3);
    expect(links.first.data['scene'], 'added');
    expect(links.last.data['scene'], 'disabled');
    final groups = await target
        .customSelect('SELECT * FROM proxy_groups')
        .get();
    expect(groups.single.data['url'], 'http://h');
    expect(groups.single.data['interval'], 60);
    expect(groups.single.data['lazy'], 1);
    expect(groups.single.data['max_failed_times'], 2);
    await target.close();
  });
}
