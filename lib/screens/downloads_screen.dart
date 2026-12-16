import 'package:flutter/material.dart';

import '../downloads.dart';
import '../tv.dart';
import '../widgets.dart';
import 'player.dart';

/// Downloads tab: pause / resume / cancel that actually work, speed + ETA,
/// completed files with play/delete, free-space display.
class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tv = TvController.instance.isTv;
    return Scaffold(
      extendBodyBehindAppBar: !tv,
      appBar: tv ? null : glassAppBar(context, 'Downloads'),
      body: AnimatedBuilder(
        animation: DownloadManager.instance,
        builder: (context, _) {
          final dm = DownloadManager.instance;
          final active = dm.active;
          final completed = dm.completed;
          final totalSize =
              completed.fold<int>(0, (sum, t) => sum + t.received);
          return ListView(
            cacheExtent: 800,
            clipBehavior: Clip.none,
            padding: EdgeInsets.fromLTRB(tv ? 36 : 18,
                tv ? 18 : MediaQuery.of(context).padding.top + 84,
                tv ? 36 : 18, tv ? 40 : 120),
            children: [
              if (tv)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('Downloads',
                      style: TextStyle(
                          fontSize: 26, fontWeight: FontWeight.w900)),
                ),
              // Storage bar on top, compact on TV.
              Glass(
                radius: tv ? 999 : 28,
                padding: EdgeInsets.symmetric(
                    horizontal: tv ? 18 : 18, vertical: tv ? 8 : 18),
                child: Row(children: [
                  const Icon(Icons.storage_outlined, color: kAccent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      dm.freeBytes > 0
                          ? '${formatBytes(dm.freeBytes)} free on device'
                          : 'Free space unavailable',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    onPressed: dm.refreshFreeSpace,
                  ),
                ]),
              ),
              if (active.isEmpty && completed.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 90),
                  child: EmptyState(
                    icon: Icons.download_outlined,
                    title: 'No downloads yet',
                    message:
                        'Use the download button on a stream to save it here. '
                        'Pause, resume and cancel all work.',
                  ),
                ),
              if (active.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(2, 24, 2, 10),
                  child: Text('Downloading',
                      style:
                          TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                ),
                for (final task in active) _ActiveCard(task: task),
              ],
              if (completed.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 24, 2, 10),
                  child: Text(
                      'Downloaded · ${completed.length} · ${formatBytes(totalSize)}',
                      style: const TextStyle(
                          fontSize: 19, fontWeight: FontWeight.w800)),
                ),
                for (final task in completed) _CompletedCard(task: task),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ActiveCard extends StatelessWidget {
  final DownloadTask task;
  const _ActiveCard({required this.task});

  String get _subtitle {
    final pct = task.total > 0 ? '${(task.progress * 100).round()}% · ' : '';
    final size = task.total > 0
        ? '${formatBytes(task.received)} / ${formatBytes(task.total)}'
        : formatBytes(task.received);
    final speed = formatSpeed(task.speedBps);
    final eta = formatEta(task.eta);
    final state = switch (task.status) {
      DownloadStatus.downloading => 'Downloading',
      DownloadStatus.paused => 'Paused',
      DownloadStatus.failed => 'Failed',
      DownloadStatus.completed => 'Done',
    };
    return [
      state,
      '$pct$size',
      if (speed.isNotEmpty) speed,
      if (eta.isNotEmpty) eta,
      if (task.error != null) task.error!,
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final dm = DownloadManager.instance;
    final downloading = task.status == DownloadStatus.downloading;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            PosterImage(url: task.poster, width: 46, height: 68, radius: 10),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(task.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(_subtitle,
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.65),
                            fontSize: 12.5)),
                  ]),
            ),
            if (downloading)
              IconButton(
                icon: const Icon(Icons.pause_circle_outline, size: 30),
                tooltip: 'Pause',
                onPressed: () => dm.pause(task),
              )
            else
              IconButton(
                icon: const Icon(Icons.play_circle_outline,
                    size: 30, color: kAccent),
                tooltip:
                    task.status == DownloadStatus.failed ? 'Retry' : 'Resume',
                onPressed: () => dm.resume(task),
              ),
            IconButton(
              icon: const Icon(Icons.cancel_outlined, size: 28),
              tooltip: 'Cancel and delete partial file',
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Cancel download?'),
                    content: Text(
                        '“${task.name}” will stop and the partial file will be deleted.'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Keep')),
                      FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Cancel download')),
                    ],
                  ),
                );
                if (ok == true) await dm.cancel(task);
              },
            ),
          ]),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: task.total > 0 ? task.progress : null,
            minHeight: 5,
            borderRadius: BorderRadius.circular(999),
            backgroundColor: Colors.white.withValues(alpha: 0.12),
            color: downloading ? kAccent : Colors.white38,
          ),
        ]),
      ),
    );
  }
}

class _CompletedCard extends StatelessWidget {
  final DownloadTask task;
  const _CompletedCard({required this.task});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        leading:
            PosterImage(url: task.poster, width: 46, height: 68, radius: 10),
        title: Text(task.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(formatBytes(task.received)),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: 'Delete file',
          onPressed: () => DownloadManager.instance.deleteCompleted(task),
        ),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PlayerScreen(url: task.path, title: task.name),
          ),
        ),
      ),
    );
  }
}
