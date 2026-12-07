import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/device.dart';
import '../services/device_online_debouncer.dart';
import '../services/supabase_service.dart';
import '../services/theme_controller.dart';
import '../utils/error_mapper.dart';
import '../theme/app_theme.dart';
import '../theme/design_tokens.dart';
import '../widgets/primary_button.dart';
import '../widgets/standard_card.dart';
import '../widgets/status_chip.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final devices = context.watch<List<Device>>();
    final device = devices.isEmpty ? null : devices.first;
    final service = context.read<SupabaseService>();
    final themeController = context.watch<ThemeController>();
    final theme = Theme.of(context);
    final dateFormat = DateFormat('MMM d, y · h:mm a');

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: DesignTokens.spacingSmall),
        children: [
          StandardCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Appearance',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: DesignTokens.spacingMedium),
                SegmentedButton<ThemeMode>(
                  segments: const [
                    ButtonSegment(
                      value: ThemeMode.light,
                      label: Text('Light'),
                      icon: Icon(Icons.light_mode_outlined),
                    ),
                    ButtonSegment(
                      value: ThemeMode.dark,
                      label: Text('Dark'),
                      icon: Icon(Icons.dark_mode_outlined),
                    ),
                    ButtonSegment(
                      value: ThemeMode.system,
                      label: Text('System'),
                      icon: Icon(Icons.brightness_auto_outlined),
                    ),
                  ],
                  selected: {themeController.themeMode},
                  onSelectionChanged: (selection) =>
                      themeController.setThemeMode(selection.first),
                ),
                const SizedBox(height: DesignTokens.spacingLarge),
                Text(
                  'Accent color',
                  style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                ),
                const SizedBox(height: DesignTokens.spacingMedium),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 5,
                    mainAxisSpacing: DesignTokens.spacingSmall,
                    crossAxisSpacing: DesignTokens.spacingSmall,
                  ),
                  itemCount: kAccentPresets.length,
                  itemBuilder: (context, index) {
                    final preset = kAccentPresets[index];
                    final selected = preset.color.toARGB32() ==
                        themeController.accentColor.toARGB32();
                    return GestureDetector(
                      onTap: () => themeController.setAccentColor(preset.color),
                      child: Tooltip(
                        message: preset.name,
                        child: Container(
                          decoration: BoxDecoration(
                            color: preset.color,
                            shape: BoxShape.circle,
                            border: selected
                                ? Border.all(color: theme.colorScheme.onSurface, width: 3)
                                : null,
                          ),
                          child: selected
                              ? const Icon(Icons.check, color: Colors.white, size: 18)
                              : null,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          StandardCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Detailed Customization',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: DesignTokens.spacingLarge),
                Text(
                  'Card Roundness: ${themeController.cardRadius.toInt()}px',
                  style: theme.textTheme.labelLarge,
                ),
                Slider(
                  value: themeController.cardRadius,
                  min: 0,
                  max: 32,
                  divisions: 8,
                  onChanged: (v) => themeController.setCardRadius(v),
                ),
                const SizedBox(height: DesignTokens.spacingSmall),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('True Black Mode'),
                  subtitle: const Text('Pure black background in dark mode'),
                  value: themeController.useTrueBlack,
                  onChanged: (v) => themeController.setUseTrueBlack(v),
                ),
                const Divider(height: DesignTokens.spacingXLarge),
                Text(
                  'UI Density',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: DesignTokens.spacingMedium),
                SegmentedButton<AppDensity>(
                  segments: const [
                    ButtonSegment(value: AppDensity.standard, label: Text('Standard')),
                    ButtonSegment(value: AppDensity.comfortable, label: Text('Comfort')),
                    ButtonSegment(value: AppDensity.compact, label: Text('Compact')),
                  ],
                  selected: {themeController.density},
                  onSelectionChanged: (selection) =>
                      themeController.setDensity(selection.first),
                ),
              ],
            ),
          ),
          if (device != null) _CurrentLimitCard(device: device),
          _DeviceStatusCard(device: device, dateFormat: dateFormat),
          StandardCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: DesignTokens.spacingMedium,
                vertical: DesignTokens.spacingXSmall,
              ),
              leading: const Icon(Icons.email_outlined),
              title: const Text('Signed in as'),
              subtitle: Text(service.currentUser?.email ?? 'Unknown'),
            ),
          ),
          const SizedBox(height: DesignTokens.spacingLarge),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: DesignTokens.spacingMedium),
            child: PrimaryButton(
              onPressed: () => service.signOut(),
              label: 'Sign Out',
              icon: Icons.logout,
              isDanger: true,
            ),
          ),
          const SizedBox(height: DesignTokens.spacingXLarge),
        ],
      ),
    );
  }
}

/// Device.isOnline depends on wall-clock time (how long since lastSeen), not
/// just on new data arriving, so this re-checks on a timer -- otherwise the
/// status chip would only update on the next Supabase realtime event, same
/// as ConnectionIndicator and the dashboard's offline banner. Uses
/// [DeviceOnlineDebouncer] so a transient offline flip doesn't flash the
/// chip on and off.
class _DeviceStatusCard extends StatefulWidget {
  const _DeviceStatusCard({required this.device, required this.dateFormat});

  final Device? device;
  final DateFormat dateFormat;

  @override
  State<_DeviceStatusCard> createState() => _DeviceStatusCardState();
}

class _DeviceStatusCardState extends State<_DeviceStatusCard> {
  Timer? _ticker;
  final _onlineDebouncer = DeviceOnlineDebouncer();

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
    final theme = Theme.of(context);
    final online = _onlineDebouncer.update(device);

    return StandardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                device?.deviceName ?? 'No device registered',
                style: theme.textTheme.titleMedium,
              ),
              if (device != null)
                StatusChip(
                  label: online ? 'ONLINE' : 'OFFLINE',
                  color: online ? AppColors.success : AppColors.danger,
                ),
            ],
          ),
          if (device != null) ...[
            const SizedBox(height: DesignTokens.spacingMedium),
            _InfoRow('Firmware version', device.firmwareVersion ?? 'Unknown'),
            _InfoRow(
              'Last seen',
              device.lastSeen == null
                  ? 'Never'
                  : widget.dateFormat.format(device.lastSeen!.toLocal()),
            ),
          ],
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DesignTokens.spacingXSmall),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6))),
          Text(value),
        ],
      ),
    );
  }
}

/// Edits devices.current_limit_a: the current above which the firmware trips
/// a channel's breaker and the app sounds the overcurrent alarm.
class _CurrentLimitCard extends StatefulWidget {
  const _CurrentLimitCard({required this.device});

  final Device device;

  @override
  State<_CurrentLimitCard> createState() => _CurrentLimitCardState();
}

class _CurrentLimitCardState extends State<_CurrentLimitCard> {
  static const _presets = [0.5, 1.0, 2.0, 5.0, 10.0];

  late final TextEditingController _controller =
      TextEditingController(text: formatAmps(widget.device.currentLimitA));
  bool _saving = false;
  String? _error;

  /// The limit currently stored in Supabase as far as this card knows. Set
  /// straight after a successful save, because the devices stream may echo
  /// the new value late or not at all -- comparing against the widget's
  /// stale value would disable Save when the user goes back to it (e.g.
  /// 3 A -> save 2 A -> type 3 A again).
  late double _savedLimit = widget.device.currentLimitA;

  @override
  void didUpdateWidget(covariant _CurrentLimitCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Follow changes made elsewhere (another admin, another device of
    // ours), unless the user is mid-edit.
    final limit = widget.device.currentLimitA;
    if (limit != oldWidget.device.currentLimitA) {
      final wasDirty = _dirty(_savedLimit);
      _savedLimit = limit;
      if (!wasDirty) _controller.text = formatAmps(limit);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double? get _parsed => double.tryParse(_controller.text.trim());

  bool _dirty(double saved) => _parsed != saved;

  String? _validate(double? value) {
    if (value == null) return 'Enter a number';
    if (value < kMinCurrentLimitA || value > kMaxCurrentLimitA) {
      return 'Must be between ${formatAmps(kMinCurrentLimitA)} and '
          '${formatAmps(kMaxCurrentLimitA)} A';
    }
    return null;
  }

  Future<void> _save() async {
    final value = _parsed;
    final error = _validate(value);
    setState(() => _error = error);
    if (error != null) return;
    // Two decimals is finer than the PZEM's own current resolution needs.
    final amps = double.parse(value!.toStringAsFixed(2));

    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<SupabaseService>().updateCurrentLimit(
            deviceId: widget.device.id,
            amps: amps,
          );
      _controller.text = formatAmps(amps);
      if (mounted) setState(() => _savedLimit = amps);
      messenger.showSnackBar(SnackBar(
        content: Text('Current limit set to ${formatAmps(amps)} A'),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text('Could not save limit: ${ErrorMapper.map(e)}'),
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final saved = _savedLimit;
    final dirty = _dirty(saved);

    return StandardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Overcurrent Protection', style: theme.textTheme.titleMedium),
          const SizedBox(height: DesignTokens.spacingXSmall),
          Text(
            'A channel drawing more than this is switched off by the device '
            'and raises the alarm in the app. Currently ${formatAmps(saved)} A.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: DesignTokens.spacingMedium),
          TextField(
            controller: _controller,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
            ],
            decoration: InputDecoration(
              labelText: 'Current limit',
              suffixText: 'A',
              errorText: _error,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: DesignTokens.spacingSmall),
          Wrap(
            spacing: DesignTokens.spacingSmall,
            children: [
              for (final preset in _presets)
                ChoiceChip(
                  label: Text('${formatAmps(preset)} A'),
                  selected: _parsed == preset,
                  onSelected: _saving
                      ? null
                      : (_) => setState(() {
                            _controller.text = formatAmps(preset);
                            _error = null;
                          }),
                ),
            ],
          ),
          const SizedBox(height: DesignTokens.spacingMedium),
          PrimaryButton(
            onPressed: dirty ? _save : null,
            isLoading: _saving,
            label: 'Save Limit',
            icon: Icons.bolt,
          ),
        ],
      ),
    );
  }
}
