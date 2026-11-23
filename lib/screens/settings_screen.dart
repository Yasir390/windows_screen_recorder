import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../services/ffmpeg.dart';
import '../services/settings.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppSettings.instance;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(32, 28, 32, 32),
        children: [
          Text('Settings', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 20),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: const Text('Save recordings to'),
                  subtitle: Text(s.outputDir),
                  trailing: Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: () => Process.run('explorer', [s.outputDir]),
                        child: const Text('Open'),
                      ),
                      FilledButton.tonal(
                        onPressed: () async {
                          final dir = await getDirectoryPath(
                            initialDirectory: s.outputDir,
                            confirmButtonText: 'Select',
                          );
                          if (dir != null) {
                            await Directory(dir).create(recursive: true);
                            await s.update((x) => x.outputDir = dir);
                          }
                        },
                        child: const Text('Change'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.timer_outlined),
                  title: const Text('3-second countdown before recording'),
                  value: s.countdown,
                  onChanged: (v) => s.update((x) => x.countdown = v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.mouse_outlined),
                  title: const Text('Show mouse cursor in recordings'),
                  value: s.showCursor,
                  onChanged: (v) => s.update((x) => x.showCursor = v),
                ),
                const Divider(height: 1),
                FutureBuilder<VideoEncoder>(
                  future: FFmpeg.bestEncoder(),
                  builder: (context, snap) => SwitchListTile(
                    secondary: const Icon(Icons.memory),
                    title: const Text('Use software encoder'),
                    subtitle: Text(
                      snap.hasData
                          ? 'Detected: ${snap.data!.label}. Turn on only if recordings fail or look broken.'
                          : 'Detecting…',
                    ),
                    value: s.forceSoftwareEncoder,
                    onChanged: (v) =>
                        s.update((x) => x.forceSoftwareEncoder = v),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('Theme'),
                  trailing: SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.system,
                        label: Text('System'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        label: Text('Light'),
                      ),
                      ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                    ],
                    selected: {s.themeMode},
                    onSelectionChanged: (v) =>
                        s.update((x) => x.themeMode = v.first),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Keyboard shortcuts (work anywhere)',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          const Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  title: Text('Start / stop recording'),
                  trailing: Text('Ctrl + Shift + R'),
                ),
                Divider(height: 1),
                ListTile(
                  title: Text('Pause / resume'),
                  trailing: Text('Ctrl + Shift + P'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Kaptura uses FFmpeg (LGPL) for capture and encoding.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
