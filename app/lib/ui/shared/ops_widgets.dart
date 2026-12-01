import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/update_service.dart';

class OpsStatusDot extends StatelessWidget {
  final Color color;
  final double size;
  final bool glow;

  const OpsStatusDot({
    super.key,
    required this.color,
    this.size = 8,
    this.glow = true,
  });

  factory OpsStatusDot.server(BuildContext context, String status, {double size = 8}) {
    final c = OpsColors.of(context);
    final color = status == 'online'
        ? c.ok
        : (status == 'offline' ? c.crit : c.textMuted);
    return OpsStatusDot(color: color, size: size, glow: status == 'online' || status == 'offline');
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: glow
            ? [
                BoxShadow(
                  color: color.withValues(alpha: 0.45),
                  blurRadius: size * 0.9,
                  spreadRadius: 0.5,
                ),
              ]
            : null,
      ),
    );
  }
}

class OpsStatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  final Color backgroundColor;
  final IconData? icon;

  const OpsStatusBadge({
    super.key,
    required this.label,
    required this.color,
    required this.backgroundColor,
    this.icon,
  });

  factory OpsStatusBadge.serverStatus(BuildContext context, String status) {
    final c = OpsColors.of(context);
    if (status == 'online') {
      return OpsStatusBadge(label: '在线', color: c.ok, backgroundColor: c.okSoft, icon: Icons.circle);
    }
    if (status == 'offline') {
      return OpsStatusBadge(label: '离线', color: c.crit, backgroundColor: c.critSoft, icon: Icons.error_outline);
    }
    return OpsStatusBadge(label: status.isEmpty ? '未知' : status, color: c.textMuted, backgroundColor: c.bgSubtle);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: icon == Icons.circle ? 7 : 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
          ),
        ],
      ),
    );
  }
}

class OpsKpiTile extends StatelessWidget {
  final String label;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color accentColor;

  const OpsKpiTile({
    super.key,
    required this.label,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.bgSurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 12.5, color: c.textSecondary, fontWeight: FontWeight.w500),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 15, color: accentColor),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(fontSize: 11.5, color: c.textMuted),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class OpsMetricBar extends StatelessWidget {
  final String label;
  final double pct;
  final String detail;

  const OpsMetricBar({
    super.key,
    required this.label,
    required this.pct,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final fillColor = pct >= 85 ? c.crit : (pct >= 70 ? c.warn : c.brand);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                label,
                style: TextStyle(fontSize: 13, color: c.textSecondary),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '$detail (${pct.toStringAsFixed(1)}%)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: c.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: (pct / 100).clamp(0.0, 1.0),
            minHeight: 5,
            color: fillColor,
            backgroundColor: c.bgSubtle,
          ),
        ),
      ],
    );
  }
}

class OpsMiniBar extends StatelessWidget {
  final String label;
  final double pct;
  final Color? color;

  const OpsMiniBar({
    super.key,
    required this.label,
    required this.pct,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final fillColor = color ?? (pct >= 85 ? c.crit : (pct >= 70 ? c.warn : c.brand));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: TextStyle(fontSize: 11, color: c.textMuted, fontWeight: FontWeight.w500)),
            Text(
              '${pct.toStringAsFixed(0)}%',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: pct >= 85 ? c.crit : c.textSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: (pct / 100).clamp(0.0, 1.0),
            minHeight: 4,
            color: fillColor,
            backgroundColor: c.bgSubtle,
          ),
        ),
      ],
    );
  }
}

class OpsSectionCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  const OpsSectionCard({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.bgSurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.textPrimary)),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(subtitle!, style: TextStyle(fontSize: 12.5, color: c.textMuted)),
                    ],
                  ],
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class OpsEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  const OpsEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      decoration: BoxDecoration(
        color: c.bgSurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: c.brandSoft, shape: BoxShape.circle),
              child: Icon(icon, size: 28, color: c.brand),
            ),
            const SizedBox(height: 14),
            Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.textPrimary), textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(subtitle, style: TextStyle(fontSize: 13, color: c.textSecondary), textAlign: TextAlign.center),
            if (action != null) ...[
              const SizedBox(height: 16),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

class MobileGroupedSection extends StatelessWidget {
  final String? header;
  final String? footer;
  final Widget? headerTrailing;
  final List<Widget> children;

  const MobileGroupedSection({
    super.key,
    this.header,
    this.footer,
    this.headerTrailing,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null || headerTrailing != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Row(
              children: [
                if (header != null)
                  Expanded(
                    child: Text(
                      header!,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: c.textMuted,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                if (headerTrailing != null) headerTrailing!,
              ],
            ),
          ),
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Container(
            color: c.bgSurface,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  children[i],
                  if (i < children.length - 1)
                    Divider(
                      height: 0.5,
                      thickness: 0.5,
                      indent: 16,
                      endIndent: 16,
                      color: c.borderSubtle.withValues(alpha: 0.7),
                    ),
                ],
              ],
            ),
          ),
        ),
        if (footer != null && footer!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
            child: Text(footer!, style: TextStyle(fontSize: 12, color: c.textMuted)),
          ),
      ],
    );
  }
}

class MobileGroupedRow extends StatelessWidget {
  final IconData? icon;
  final Color? iconColor;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final String? valueText;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const MobileGroupedRow({
    super.key,
    this.icon,
    this.iconColor,
    this.leading,
    required this.title,
    this.subtitle,
    this.valueText,
    this.trailing,
    this.showChevron = false,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final effectiveIconColor = iconColor ?? c.brand;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 54),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: 12),
              ] else if (icon != null) ...[
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: effectiveIconColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, size: 18, color: effectiveIconColor),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: c.textPrimary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: TextStyle(fontSize: 12.5, color: c.textMuted),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (valueText != null && valueText!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  flex: 0,
                  child: Text(
                    valueText!,
                    style: TextStyle(fontSize: 13.5, color: c.textSecondary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              if (trailing != null) ...[
                const SizedBox(width: 6),
                trailing!,
              ],
              if (showChevron) ...[
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 20, color: c.textMuted),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class MobilePickerOption<T> {
  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;

  const MobilePickerOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
  });
}

Future<T?> showMobilePickerSheet<T>({
  required BuildContext context,
  required String title,
  required List<MobilePickerOption<T>> options,
  T? currentValue,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) {
      final c = OpsColors.of(ctx);
      final maxHeight = MediaQuery.of(ctx).size.height * 0.68;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Text(
                  title,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textPrimary),
                ),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  itemCount: options.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                  itemBuilder: (_, i) {
                    final opt = options[i];
                    final selected = opt.value == currentValue;
                    return Material(
                      color: selected ? c.brandSoft : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          Navigator.pop(ctx, opt.value);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          child: Row(
                            children: [
                              if (opt.icon != null) ...[
                                Icon(opt.icon, size: 20, color: selected ? c.brand : c.textSecondary),
                                const SizedBox(width: 12),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      opt.label,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                                        color: selected ? c.brand : c.textPrimary,
                                      ),
                                    ),
                                    if (opt.subtitle != null && opt.subtitle!.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(opt.subtitle!, style: TextStyle(fontSize: 12, color: c.textMuted)),
                                    ],
                                  ],
                                ),
                              ),
                              if (selected) Icon(Icons.check_rounded, size: 20, color: c.brand),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class MobilePickerField extends StatelessWidget {
  final String label;
  final String valueText;
  final String? hint;
  final IconData? icon;
  final VoidCallback onTap;

  const MobilePickerField({
    super.key,
    required this.label,
    required this.valueText,
    this.hint,
    this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final isEmpty = valueText.isEmpty;
    return Material(
      color: c.bgElevated,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 19, color: c.textSecondary),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: TextStyle(fontSize: 11.5, color: c.textMuted)),
                    const SizedBox(height: 2),
                    Text(
                      isEmpty ? (hint ?? '请选择') : valueText,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: isEmpty ? c.textMuted : c.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Icon(Icons.unfold_more_rounded, size: 20, color: c.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class MobileFormScaffold extends StatelessWidget {
  final String title;
  final String actionLabel;
  final bool saving;
  final VoidCallback? onSave;
  final List<Widget>? extraActions;
  final Widget body;

  const MobileFormScaffold({
    super.key,
    required this.title,
    this.actionLabel = '保存',
    this.saving = false,
    this.onSave,
    this.extraActions,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          tooltip: '关闭',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(title),
        actions: [
          if (extraActions != null) ...extraActions!,
          if (onSave != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                onPressed: saving ? null : onSave,
                child: saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(actionLabel),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: body,
      ),
    );
  }
}

class MobileAvatarButton extends ConsumerWidget {
  final String username;
  final VoidCallback onTap;
  final bool? showBadge;

  const MobileAvatarButton({
    super.key,
    required this.username,
    required this.onTap,
    this.showBadge,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = OpsColors.of(context);
    final letter = username.trim().isEmpty ? 'U' : username.trim().substring(0, 1).toUpperCase();
    final hasUpdate = showBadge ?? (ref.watch(updateStateProvider).valueOrNull?.hasUpdate == true);
    return Tooltip(
      message: hasUpdate ? '设置与系统管理（有新版本可用）' : '设置与系统管理',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.brandSoft,
                shape: BoxShape.circle,
                border: Border.all(color: c.brand.withValues(alpha: 0.4)),
              ),
              child: Text(
                letter,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c.brand),
              ),
            ),
            if (hasUpdate)
              Positioned(
                right: -1,
                top: -1,
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: c.brand,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.bgCanvas, width: 1.5),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class MobileSegmentBar<T> extends StatelessWidget {
  final List<({T value, String label})> items;
  final T selected;
  final ValueChanged<T> onChanged;

  const MobileSegmentBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: c.bgElevated,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final item in items)
            Expanded(
              child: GestureDetector(
                onTap: () {
                  if (item.value != selected) {
                    HapticFeedback.selectionClick();
                    onChanged(item.value);
                  }
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                  decoration: BoxDecoration(
                    color: item.value == selected ? c.bgSurface : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: item.value == selected ? FontWeight.w600 : FontWeight.w500,
                      color: item.value == selected ? c.textPrimary : c.textMuted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
