import 'dart:convert';

/// Cealing-Host rules are `[domains, fakeSNI, ip]` triples. Domain markers
/// keep their upstream meaning: `*` matches any run, `^` excludes, a leading
/// `^` disables an entry, `#` marks browser-only, `$` marks global-only.
/// A null fake SNI removes the extension; an empty one generates a host.

/// Normalizes one entry, returning null when it is unusable.
List<Object?>? normalizeCealingRule(Object? raw) {
  if (raw is! List || raw.length < 3) {
    return null;
  }
  final domainList = raw[0];
  if (domainList is! List) {
    return null;
  }
  final domains = domainList
      .whereType<String>()
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  if (domains.isEmpty) {
    return null;
  }
  final sni = raw[1];
  if (sni != null && sni is! String) {
    return null;
  }
  final ip = raw[2];
  if (ip != null && ip is! String) {
    return null;
  }
  return [domains, sni, (ip ?? '').trim()];
}

/// Drops `//` and `/* */` comments and trailing commas outside strings.
String stripJsonComments(String source) {
  final buffer = StringBuffer();
  var inString = false;
  for (var i = 0; i < source.length; i++) {
    final char = source[i];
    if (inString) {
      buffer.write(char);
      if (char == r'\' && i + 1 < source.length) {
        i++;
        buffer.write(source[i]);
      } else if (char == '"') {
        inString = false;
      }
      continue;
    }
    if (char == '"') {
      inString = true;
      buffer.write(char);
      continue;
    }
    final next = i + 1 < source.length ? source[i + 1] : '';
    if (char == '/' && next == '/') {
      while (i < source.length && source[i] != '\n') {
        i++;
      }
      buffer.write('\n');
      continue;
    }
    if (char == '/' && next == '*') {
      i += 2;
      while (i + 1 < source.length &&
          !(source[i] == '*' && source[i + 1] == '/')) {
        i++;
      }
      i++;
      continue;
    }
    if (char == ',') {
      var j = i + 1;
      while (j < source.length && ' \t\r\n'.contains(source[j])) {
        j++;
      }
      if (j < source.length && (source[j] == ']' || source[j] == '}')) {
        continue;
      }
    }
    buffer.write(char);
  }
  return buffer.toString();
}

/// Parses a document into the normalized form the core expects.
List<Object?>? parseCealingRules(String text) {
  final candidates = <String>{text, stripJsonComments(text)};
  Object? decoded;
  for (final candidate in candidates) {
    try {
      decoded = jsonDecode(candidate);
      break;
    } catch (_) {
      decoded = null;
    }
  }
  if (decoded is! List || decoded.isEmpty) {
    return null;
  }
  final rules = <Object?>[];
  for (final entry in decoded) {
    final rule = normalizeCealingRule(entry);
    if (rule != null) {
      rules.add(rule);
    }
  }
  return rules.isEmpty ? null : rules;
}

/// Replaces entries whose domain set already appears, keeping first order.
List<Object?> mergeCealingRules(
  List<Object?> existing,
  List<Object?> incoming,
) {
  final merged = <String, List<Object?>>{};
  for (final entry in [...existing, ...incoming]) {
    final rule = normalizeCealingRule(entry);
    if (rule == null) {
      continue;
    }
    merged[(rule[0] as List).join(',')] = rule;
  }
  return merged.values.toList();
}

/// Renders [rules] as an indented JSON document for the editor.
String encodeCealingRules(List<Object?> rules) {
  return const JsonEncoder.withIndent('  ').convert(rules);
}
