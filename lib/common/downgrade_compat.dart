import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:fl_clash/database/database.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'constant.dart';
import 'path.dart';

const int _legacyDatabaseVersion = 2;
const String _databaseBackupSuffix = '.v26.bak';

const Set<String> _legacyHotActions = {'start', 'view', 'mode', 'proxy', 'tun'};
const Set<String> _legacyKeyboardModifiers = {
  'alt',
  'capsLock',
  'control',
  'fn',
  'meta',
  'shift',
};
const Set<String> _newerIconStyles = {'filled', 'plain', 'hidden'};
const Set<String> _newerCardTypes = {'loose', 'standard', 'compact'};
const Set<String> _ignoredConfigKeys = {
  'upgradeVersion',
  'applied_config_md5',
  'system_dns_record',
  'boot_record',
  'acceptedDisclaimerVersion',
  'bypassPrivateRoute',
};

Map<String, Object?> asConfigMap(Object? value) =>
    value is Map<String, Object?> ? value : <String, Object?>{};

String asString(Object? value) => value is String ? value : '';

int? asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

bool asBool(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) return value == 'true' || value == '1';
  return false;
}

int asVersion(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

Object? _jsonOr(Object? value, String fallback) =>
    value is String && value.isNotEmpty ? value : fallback;

String mapLegacyIconStyle(Object? value) {
  final name = asString(value);
  return switch (name) {
    'filled' => 'standard',
    'plain' => 'icon',
    'hidden' => 'none',
    _ => name.isEmpty ? 'standard' : name,
  };
}

String mapLegacyCardType(Object? value) {
  final name = asString(value);
  return switch (name) {
    'loose' => 'expand',
    'standard' => 'shrink',
    'compact' => 'shrink',
    _ => name.isEmpty ? 'expand' : name,
  };
}

bool isNewerConfigMap(Map<String, Object?> configMap) {
  if (configMap.containsKey('windowGeometry') &&
      !configMap.containsKey('windowProps')) {
    return true;
  }
  for (final key in const ['tabAnimation', 'userAgents', 'colorStyle']) {
    if (asConfigMap(configMap['appSettingProps']).containsKey(key) ||
        asConfigMap(configMap['themeProps']).containsKey(key)) {
      return true;
    }
  }
  final styles = asConfigMap(configMap['proxiesStyleProps']);
  if (_newerIconStyles.contains(styles['iconStyle']) ||
      _newerCardTypes.contains(styles['cardType'])) {
    return true;
  }
  final hotKeyActions = configMap['hotKeyActions'];
  if (hotKeyActions is List) {
    for (final item in hotKeyActions) {
      final action = asConfigMap(item)['action'];
      if (action is String && !_legacyHotActions.contains(action)) {
        return true;
      }
    }
  }
  final networkProps = asConfigMap(configMap['networkProps']);
  if (configMap.containsKey('acceptedDisclaimerVersion') ||
      networkProps.containsKey('bypassPrivateRoute') ||
      configMap.containsKey('bypassPrivateRoute')) {
    return true;
  }
  return asConfigMap(
    configMap['patchClashConfig'],
  ).containsKey('dnsOverrideKeys');
}

List<Map<String, Object?>> filterLegacyHotKeyActions(Object? value) {
  if (value is! List) return const <Map<String, Object?>>[];
  final result = <Map<String, Object?>>[];
  for (final item in value) {
    final action = asConfigMap(item);
    final name = asString(action['action']);
    if (!_legacyHotActions.contains(name)) continue;
    final adapted = Map<String, Object?>.from(action);
    final modifiers = action['modifiers'];
    if (modifiers is List) {
      adapted['modifiers'] = modifiers
          .where(
            (item) => item is String && _legacyKeyboardModifiers.contains(item),
          )
          .toList();
    }
    result.add(adapted);
  }
  return result;
}

bool deriveOverrideDns(Object? value) {
  if (value is bool) return value;
  if (value is Iterable) return value.isNotEmpty;
  if (value is Map) return value.isNotEmpty;
  return asString(value).isNotEmpty;
}

String extractCustomUserAgent(Object? value) {
  if (value is String) return value;
  if (value is Map) {
    for (final key in const ['custom', 'customUserAgent', 'customUA']) {
      final candidate = extractCustomUserAgent(value[key]);
      if (candidate.isNotEmpty) return candidate;
    }
    for (final entry in value.entries) {
      final key = asString(entry.key).toLowerCase();
      if (key.contains('custom')) {
        final candidate = extractCustomUserAgent(entry.value);
        if (candidate.isNotEmpty) return candidate;
      }
    }
    return '';
  }
  if (value is List) {
    for (final item in value) {
      if (item is! Map) continue;
      final isCustom = item.entries.any(
        (entry) =>
            asBool(entry.value) && asString(entry.key).contains('custom'),
      );
      if (!isCustom) continue;
      for (final itemValue in item.values) {
        final candidate = extractCustomUserAgent(itemValue);
        if (candidate.isNotEmpty && candidate != 'true') return candidate;
      }
    }
    return '';
  }
  return '';
}

Map<String, Object?> adaptConfigMap(Map<String, Object?> configMap) {
  final result = Map<String, Object?>.from(configMap);
  final windowGeometry = result.remove('windowGeometry');
  if (windowGeometry != null) {
    result['windowProps'] = windowGeometry;
  }
  for (final key in _ignoredConfigKeys) {
    result.remove(key);
  }

  final patchClashConfig = asConfigMap(configMap['patchClashConfig']);
  final testUrl = patchClashConfig['test-url'] ?? patchClashConfig['testUrl'];
  result['overrideDns'] = deriveOverrideDns(
    patchClashConfig['dnsOverrideKeys'],
  );

  final appSettingProps = Map<String, Object?>.from(
    asConfigMap(configMap['appSettingProps']),
  );
  if (testUrl is String && testUrl.isNotEmpty) {
    appSettingProps['testUrl'] = testUrl;
  }
  appSettingProps['isAnimateToPage'] =
      asString(appSettingProps['tabAnimation']) == 'fade' ||
      asString(configMap['tabAnimation']) == 'fade';
  final disclaimerVersion =
      configMap['acceptedDisclaimerVersion'] ??
      appSettingProps['acceptedDisclaimerVersion'];
  appSettingProps['disclaimerAccepted'] = asVersion(disclaimerVersion) > 0;
  appSettingProps['customUserAgent'] = extractCustomUserAgent(
    appSettingProps['userAgents'] ?? configMap['userAgents'],
  );
  appSettingProps.remove('tabAnimation');
  appSettingProps.remove('userAgents');
  appSettingProps.remove('acceptedDisclaimerVersion');
  result['appSettingProps'] = appSettingProps;

  final networkProps = Map<String, Object?>.from(
    asConfigMap(configMap['networkProps']),
  );
  final bypassPrivateRoute =
      networkProps['bypassPrivateRoute'] ?? configMap['bypassPrivateRoute'];
  networkProps['routeMode'] = asBool(bypassPrivateRoute)
      ? 'bypassPrivate'
      : 'config';
  networkProps.remove('bypassPrivateRoute');
  result['networkProps'] = networkProps;

  final themeProps = Map<String, Object?>.from(
    asConfigMap(configMap['themeProps']),
  );
  final colorStyle = themeProps['colorStyle'] ?? configMap['colorStyle'];
  if (colorStyle != null) {
    themeProps['schemeVariant'] = asString(colorStyle) == 'monochrome'
        ? 'monochrome'
        : 'tonalSpot';
  }
  themeProps.remove('colorStyle');
  result['themeProps'] = themeProps;

  final proxiesStyleProps = Map<String, Object?>.from(
    asConfigMap(configMap['proxiesStyleProps']),
  );
  final iconStyle = proxiesStyleProps['iconStyle'];
  if (iconStyle != null) {
    proxiesStyleProps['iconStyle'] = mapLegacyIconStyle(iconStyle);
  }
  final cardType = proxiesStyleProps['cardType'];
  if (cardType != null) {
    proxiesStyleProps['cardType'] = mapLegacyCardType(cardType);
  }
  result['proxiesStyleProps'] = proxiesStyleProps;

  result['hotKeyActions'] = filterLegacyHotKeyActions(
    configMap['hotKeyActions'],
  );
  return result;
}

Future<void> adaptNewerDataIfNeeded() async {
  await _adaptConfigIfNeeded();
  await _adaptDatabaseIfNeeded();
}

Future<void> _adaptConfigIfNeeded() async {
  try {
    final preferences = await SharedPreferences.getInstance();
    final configString = preferences.getString(configKey);
    if (configString == null) return;
    final configMap = json.decode(configString) as Map<String, Object?>;
    if (!isNewerConfigMap(configMap)) return;
    final adapted = adaptConfigMap(configMap);
    await preferences.setString(configKey, json.encode(adapted));
    developer.log(
      'adapted newer shared_preferences config to 0.8.94 format',
      name: 'downgrade_compat',
    );
  } catch (error, stack) {
    developer.log(
      'config adaptation skipped: $error\n$stack',
      name: 'downgrade_compat',
    );
  }
}

Future<int> readDatabaseUserVersion(File file) async {
  final handle = await file.open();
  try {
    final header = await handle.read(64);
    if (header.length < 64) return 0;
    return ByteData.sublistView(header).getUint32(60, Endian.big);
  } finally {
    await handle.close();
  }
}

Future<void> _adaptDatabaseIfNeeded() async {
  final databaseFile = File(await appPath.databasePath);
  if (!await databaseFile.exists()) return;
  final userVersion = await readDatabaseUserVersion(databaseFile);
  if (userVersion <= _legacyDatabaseVersion) return;
  final backupFile = File('${databaseFile.path}$_databaseBackupSuffix');
  try {
    if (!await backupFile.exists()) {
      await databaseFile.copy(backupFile.path);
    }
    await databaseFile.delete();
    await rewriteDatabaseFiles(databaseFile, backupFile);
    developer.log(
      'adapted database user_version $userVersion to $_legacyDatabaseVersion',
      name: 'downgrade_compat',
    );
  } catch (error, stack) {
    developer.log(
      'database adaptation failed, keeping backup: $error\n$stack',
      name: 'downgrade_compat',
    );
    if (await databaseFile.exists()) {
      await databaseFile.delete();
    }
  }
}

/// Rewrites a newer database file into the 0.8.94 schema.
Future<void> rewriteDatabaseFiles(File targetFile, File sourceFile) async {
  final source = Database(NativeDatabase(sourceFile));
  final target = Database(NativeDatabase(targetFile));
  try {
    await target.customSelect('SELECT 1').get();
    await _copyProfiles(source, target);
    await _copyScripts(source, target);
    await _copyRules(source, target);
    await _copyProxyGroups(source, target);
  } finally {
    await source.close();
    await target.close();
  }
}

Future<List<String>> _columnNames(Database database, String table) async {
  final rows = await database.customSelect('PRAGMA table_info($table)').get();
  return rows.map((row) => asString(row.data['name'])).toList();
}

String _columnExpression(String name, List<String> columns) =>
    columns.contains(name) ? '"$name"' : 'NULL AS "$name"';

Object? _value(Object? value, List<String> columns, String name) =>
    columns.contains(name) ? value : null;

Future<void> _copyProfiles(Database source, Database target) async {
  final columns = await _columnNames(source, 'profiles');
  final rows = await source
      .customSelect(
        'SELECT '
        '"id", "label", ${_columnExpression('current_group_name', columns)}, '
        '"url", ${_columnExpression('last_update_date', columns)}, '
        '${_columnExpression('extend_type', columns)}, '
        '${_columnExpression('overwrite_type', columns)}, '
        '${_columnExpression('script_id', columns)}, '
        '${_columnExpression('auto_update_duration_millis', columns)}, '
        '${_columnExpression('subscription_info', columns)}, '
        '${_columnExpression('auto_update', columns)}, '
        '${_columnExpression('selected_map', columns)}, '
        '${_columnExpression('unfold_set', columns)}, '
        '${_columnExpression('order', columns)} FROM profiles',
      )
      .get();
  for (final row in rows) {
    final data = row.data;
    final rawType = data['extend_type'] ?? data['overwrite_type'] ?? 'standard';
    final overwriteType = asString(rawType) == 'custom'
        ? 'standard'
        : asString(rawType).isEmpty
        ? 'standard'
        : asString(rawType);
    await target.customStatement(
      'INSERT OR REPLACE INTO profiles '
      '(id, label, current_group_name, url, last_update_date, overwrite_type, '
      'script_id, auto_update_duration_millis, subscription_info, auto_update, '
      'selected_map, unfold_set, "order") '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        asInt(data['id']),
        asString(data['label']),
        data['current_group_name'],
        asString(data['url']),
        data['last_update_date'],
        overwriteType,
        asInt(_value(data['script_id'], columns, 'script_id')),
        asInt(
              _value(
                data['auto_update_duration_millis'],
                columns,
                'auto_update_duration_millis',
              ),
            ) ??
            0,
        data['subscription_info'],
        asBool(data['auto_update']) ? 1 : 0,
        _jsonOr(data['selected_map'], '{}'),
        _jsonOr(data['unfold_set'], '[]'),
        asInt(data['order']),
      ],
    );
  }
}

Future<void> _copyScripts(Database source, Database target) async {
  final columns = await _columnNames(source, 'scripts');
  final rows = await source
      .customSelect(
        'SELECT "id", "label", '
        '${_columnExpression('last_update_time', columns)} FROM scripts',
      )
      .get();
  for (final row in rows) {
    await target.customStatement(
      'INSERT OR REPLACE INTO scripts (id, label, last_update_time) '
      'VALUES (?, ?, ?)',
      [
        asInt(row.data['id']),
        asString(row.data['label']),
        row.data['last_update_time'],
      ],
    );
  }
}

Future<void> _copyRules(Database source, Database target) async {
  final ruleColumns = await _columnNames(source, 'rules');
  final linkColumns = await _columnNames(source, 'profile_rule_mapping');
  final hasProfileId = ruleColumns.contains('profile_id');
  final linkRows = <Map<String, Object?>>[];
  if (linkColumns.isNotEmpty) {
    final links = await source
        .customSelect(
          'SELECT "id", ${_columnExpression('profile_id', linkColumns)}, '
          '"rule_id", ${_columnExpression('scene', linkColumns)}, '
          '${_columnExpression('order', linkColumns)} FROM profile_rule_mapping',
        )
        .get();
    linkRows.addAll(links.map((row) => row.data));
  }
  final hasLinkData = linkRows.isNotEmpty;
  final rows = await source
      .customSelect(
        'SELECT "id", ${_columnExpression('rule_action', ruleColumns)}, '
        '${_columnExpression('content', ruleColumns)}, '
        '${_columnExpression('rule_target', ruleColumns)}, '
        '${_columnExpression('rule_provider', ruleColumns)}, '
        '${_columnExpression('sub_rule', ruleColumns)}, '
        '${_columnExpression('no_resolve', ruleColumns)}, '
        '${_columnExpression('src', ruleColumns)}, '
        '${_columnExpression('profile_id', ruleColumns)}, '
        '${_columnExpression('order', ruleColumns)} FROM rules',
      )
      .get();
  for (final row in rows) {
    final data = row.data;
    final ruleId = asInt(data['id']);
    if (ruleId == null) continue;
    await target.customStatement(
      'INSERT OR REPLACE INTO rules '
      '(id, rule_action, content, rule_target, rule_provider, sub_rule, '
      'no_resolve, src) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        ruleId,
        asString(data['rule_action']),
        data['content'],
        data['rule_target'],
        data['rule_provider'],
        data['sub_rule'],
        asBool(data['no_resolve']) ? 1 : 0,
        asBool(data['src']) ? 1 : 0,
      ],
    );
    if (hasLinkData) continue;
    final profileId = hasProfileId ? asInt(data['profile_id']) : null;
    final order = hasProfileId ? data['order']?.toString() : null;
    await _insertRuleLink(
      target,
      profileId: profileId,
      ruleId: ruleId,
      scene: profileId == null ? null : 'added',
      order: order,
    );
  }
  if (hasLinkData) {
    for (final data in linkRows) {
      final ruleId = asInt(data['rule_id']);
      if (ruleId == null) continue;
      await target.customStatement(
        'INSERT OR REPLACE INTO profile_rule_mapping '
        '(id, profile_id, rule_id, scene, "order") '
        'VALUES (?, ?, ?, ?, ?)',
        [
          asString(data['id']),
          asInt(data['profile_id']),
          ruleId,
          data['scene'],
          data['order']?.toString(),
        ],
      );
    }
    return;
  }
  if (!(await _tableExists(source, 'disabled_rules'))) return;
  final disabledColumns = await _columnNames(source, 'disabled_rules');
  final disabled = await source
      .customSelect(
        'SELECT ${_columnExpression('profile_id', disabledColumns)}, '
        '"rule_id" FROM disabled_rules',
      )
      .get();
  for (final row in disabled) {
    final ruleId = asInt(row.data['rule_id']);
    if (ruleId == null) continue;
    await _insertRuleLink(
      target,
      profileId: asInt(row.data['profile_id']),
      ruleId: ruleId,
      scene: 'disabled',
      order: null,
    );
  }
}

Future<bool> _tableExists(Database database, String table) async {
  final rows = await database
      .customSelect(
        'SELECT name FROM sqlite_master '
        "WHERE type = 'table' AND name = '$table'",
      )
      .get();
  return rows.isNotEmpty;
}

Future<void> _insertRuleLink(
  Database target, {
  required int? profileId,
  required int ruleId,
  required String? scene,
  required Object? order,
}) async {
  final parts = <String?>[profileId?.toString(), ruleId.toString(), scene];
  final key = parts.where((item) => item != null).join('_');
  await target.customStatement(
    'INSERT OR REPLACE INTO profile_rule_mapping '
    '(id, profile_id, rule_id, scene, "order") VALUES (?, ?, ?, ?, ?)',
    [key, profileId, ruleId, scene, order],
  );
}

Object? _definitionValue(Map<String, Object?> definition, String name) {
  final candidates = <String>[
    name,
    name.replaceAll('_', '-'),
    _toCamelCase(name),
  ];
  for (final key in candidates) {
    final value = definition[key];
    if (value != null) return value;
  }
  return null;
}

String _toCamelCase(String name) {
  final parts = name.split('_');
  return parts.first +
      parts
          .skip(1)
          .map(
            (part) =>
                part.isEmpty ? '' : part[0].toUpperCase() + part.substring(1),
          )
          .join();
}

String _legacyGroupColumn(String name) =>
    name == 'disable_udp' ? 'disable_u_d_p' : name;

Future<void> _copyProxyGroups(Database source, Database target) async {
  final columns = await _columnNames(source, 'proxy_groups');
  final rows = await source
      .customSelect(
        'SELECT "id", ${_columnExpression('profile_id', columns)}, '
        '"name", "type", ${_columnExpression('proxies', columns)}, '
        '${_columnExpression('use', columns)}, '
        '${_columnExpression('definition', columns)}, '
        '${_columnExpression('url', columns)}, '
        '${_columnExpression('interval', columns)}, '
        '${_columnExpression('timeout', columns)}, '
        '${_columnExpression('max_failed_times', columns)}, '
        '${_columnExpression('lazy', columns)}, '
        '${_columnExpression('disable_udp', columns)}, '
        '${_columnExpression('filter', columns)}, '
        '${_columnExpression('exclude_filter', columns)}, '
        '${_columnExpression('exclude_type', columns)}, '
        '${_columnExpression('expected_status', columns)}, '
        '${_columnExpression('include_all', columns)}, '
        '${_columnExpression('include_all_proxies', columns)}, '
        '${_columnExpression('include_all_providers', columns)}, '
        '${_columnExpression('hidden', columns)}, '
        '${_columnExpression('icon', columns)}, '
        '${_columnExpression('order', columns)} FROM proxy_groups',
      )
      .get();
  const detailKeys = [
    'url',
    'interval',
    'timeout',
    'max_failed_times',
    'lazy',
    'disable_udp',
    'filter',
    'exclude_filter',
    'exclude_type',
    'expected_status',
    'include_all',
    'include_all_proxies',
    'include_all_providers',
    'hidden',
    'icon',
  ];
  final sqlColumns = [
    'id',
    'profile_id',
    'name',
    'type',
    'proxies',
    'use',
    ...detailKeys.map(_legacyGroupColumn),
    '"order"',
  ].join(', ');
  final placeholders = List<String>.filled(
    sqlColumns.split(',').length,
    '?',
  ).join(', ');
  for (final row in rows) {
    final data = row.data;
    Map<String, Object?> definition = const <String, Object?>{};
    final rawDefinition = data['definition'];
    if (rawDefinition is String && rawDefinition.isNotEmpty) {
      try {
        definition = json.decode(rawDefinition) as Map<String, Object?>;
      } catch (_) {}
    }
    final values = <Object?>[
      asInt(data['id']),
      asInt(data['profile_id']),
      asString(data['name']),
      asString(data['type']),
      _jsonOr(data['proxies'], '[]'),
      _jsonOr(data['use'], '[]'),
      for (final key in detailKeys) _groupDetail(data, definition, key),
      data['order']?.toString(),
    ];
    await target.customStatement(
      'INSERT OR REPLACE INTO proxy_groups ($sqlColumns) '
      'VALUES ($placeholders)',
      values,
    );
  }
}

Object? _groupDetail(
  Map<String, Object?> data,
  Map<String, Object?> definition,
  String key,
) {
  final fromDefinition = _definitionValue(definition, key);
  final value = fromDefinition ?? data[key];
  final isBoolean = const [
    'lazy',
    'disable_udp',
    'include_all',
    'include_all_proxies',
    'include_all_providers',
    'hidden',
  ].contains(key);
  if (value == null) return null;
  if (isBoolean) return asBool(value) ? 1 : 0;
  if (value is List || value is Map) return json.encode(value);
  return value;
}
