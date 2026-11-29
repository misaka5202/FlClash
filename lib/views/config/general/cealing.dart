part of '../general.dart';

/// Parses bulk SNI mimic rules from pasted text. Each non-comment line is
/// "<domain><sep><alias>", with whitespace, '=', ',' or ':' as the separator.
Map<String, String> parseSniMimicRules(String text) {
  final rules = <String, String>{};
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) {
      continue;
    }
    if (line.startsWith('- ')) {
      line = line.substring(2).trim();
    }
    line = line.replaceAll('"', '').replaceAll("'", '').trim();
    if (line.isEmpty) {
      continue;
    }
    String? domain;
    String? alias;
    for (final sep in const [':', '=', ',']) {
      final i = line.indexOf(sep);
      if (i > 0 && i < line.length - 1) {
        domain = line.substring(0, i).trim();
        alias = line.substring(i + 1).trim();
        break;
      }
    }
    if (domain == null || alias == null) {
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length >= 2) {
        domain = parts.first;
        alias = parts.sublist(1).join(' ');
      }
    }
    if (domain == null || alias == null || domain.isEmpty || alias.isEmpty) {
      continue;
    }
    rules[domain] = alias;
  }
  return rules;
}

void _applySniConfig(
  WidgetRef ref,
  PatchClashConfig Function(PatchClashConfig state) update,
) {
  ref.read(patchClashConfigProvider.notifier).update(update);
  ref.read(setupActionProvider.notifier).applyProfileDebounce(force: true);
}

class SniMimicItem extends ConsumerWidget {
  const SniMimicItem({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sniMimic = ref.watch(
      patchClashConfigProvider.select((state) => state.sniMimic),
    );
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.dns),
      title: const Text('SNI Mimic'),
      subtitle: const Text('Map a blocked domain to a benign SNI'),
      widget: MapEditView(
        title: 'SNI Mimic',
        entries: sniMimic,
        keyMaxLength: TextInputLimits.domain,
        valueMaxLength: TextInputLimits.domain,
        titleBuilder: (item) => Text(item.key),
        subtitleBuilder: (item) => Text(item.value),
      ),
      onChanged: (value) {
        if (value is! Map<String, String>) {
          return;
        }
        _applySniConfig(ref, (state) => state.copyWith(sniMimic: value));
      },
    );
  }
}

class SniMimicImportItem extends ConsumerWidget {
  const SniMimicImportItem({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(
      patchClashConfigProvider.select((state) => state.sniMimic),
    );
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.importFile),
      title: const Text('批量导入 SNI 规则'),
      subtitle: const Text('粘贴多行「域名 别名」，仅改 SNI；整包规则请用 Cealing 导入'),
      widget: EditorPage(
        title: '批量导入 SNI 规则',
        content: current.entries.map((e) => '${e.key} ${e.value}').join('\n'),
        onSave: (context, _, content) async {
          final parsed = parseSniMimicRules(await content.readText());
          if (parsed.isEmpty) {
            await dialogs.showAlert(
              message: TextSpan(text: '未解析到有效规则（格式：域名 别名）'),
            );
            return;
          }
          _applySniConfig(
            ref,
            (state) => state.copyWith(sniMimic: {...state.sniMimic, ...parsed}),
          );
          await dialogs.showAlert(
            message: TextSpan(text: '已导入 ${parsed.length} 条规则'),
          );
          if (context.mounted) {
            Navigator.of(context).pop();
          }
        },
      ),
    );
  }
}

class CealingRulesItem extends ConsumerWidget {
  const CealingRulesItem({super.key});

  Future<void> _save(BuildContext context, WidgetRef ref, String text) async {
    var content = text.trim();
    if (content.isEmpty) {
      _applySniConfig(ref, (state) => state.copyWith(cealingRules: const []));
      await dialogs.showAlert(message: const TextSpan(text: '已清空 Cealing 规则'));
      if (context.mounted) {
        Navigator.of(context).pop();
      }
      return;
    }
    if (content.startsWith('http://') || content.startsWith('https://')) {
      final fetched = await request.getCealingRulesText(content);
      if (fetched == null || fetched.trim().isEmpty) {
        await dialogs.showAlert(
          message: const TextSpan(text: '下载失败，请检查网络或改用粘贴'),
        );
        return;
      }
      content = fetched.trim();
    }
    final imported = parseCealingRules(content);
    if (imported == null) {
      await dialogs.showAlert(
        message: const TextSpan(text: '未识别：需要 Cealing-Host JSON 或一个 raw 链接'),
      );
      return;
    }
    final rules = mergeCealingRules(
      ref.read(patchClashConfigProvider).cealingRules,
      imported,
    );
    _applySniConfig(ref, (state) => state.copyWith(cealingRules: rules));
    await dialogs.showAlert(
      message: TextSpan(text: '已导入，当前共 ${rules.length} 条'),
    );
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(
      patchClashConfigProvider.select((state) => state.cealingRules),
    );
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.bolt),
      title: const Text('导入 Cealing-Host 规则'),
      subtitle: Text(
        current.isEmpty
            ? '粘贴 Cealing-Host JSON 或其 raw 链接，SNI 与解析 IP 同时生效'
            : '已加载 ${current.length} 条，清空文本后保存即可移除',
      ),
      widget: EditorPage(
        title: '导入 Cealing-Host 规则',
        content: current.isEmpty ? '' : encodeCealingRules(current),
        onSave: (context, _, content) async {
          await _save(context, ref, await content.readText());
        },
      ),
    );
  }
}
