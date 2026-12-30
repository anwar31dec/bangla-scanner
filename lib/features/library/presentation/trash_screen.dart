import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/storage/app_database.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/empty_state.dart';
import '../application/library_providers.dart';
import '../data/document_repository.dart';
import 'document_actions.dart';

/// Library → Trash: documents deleted in the last 30 days. Each can be put
/// back or deleted for good; the whole trash can be emptied.
class TrashScreen extends ConsumerWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final trash = ref.watch(trashDocumentsProvider);
    final docs = trash.value ?? const <DocumentRow>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.trashTitle),
        actions: [
          if (docs.isNotEmpty)
            TextButton(
              onPressed: () => DocumentActions.emptyTrash(context, ref, docs.length),
              child: Text(l10n.emptyTrash),
            ),
        ],
      ),
      body: trash.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: EmptyState(icon: Icons.error_outline, title: l10n.errorGeneric)),
        data: (docs) => docs.isEmpty
            ? Center(
                child: EmptyState(
                  icon: Icons.auto_delete_outlined,
                  title: l10n.trashEmpty,
                  message: l10n.trashHint(DocumentRepository.trashRetention.inDays),
                ),
              )
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                itemCount: docs.length + 1,
                itemBuilder: (context, index) => index == 0
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                        child: Text(
                          l10n.trashHint(DocumentRepository.trashRetention.inDays),
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _TrashTile(doc: docs[index - 1]),
                      ),
              ),
      ),
    );
  }
}

class _TrashTile extends ConsumerWidget {
  const _TrashTile({required this.doc});

  final DocumentRow doc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final locale = context.localeTag;
    final repo = ref.watch(documentRepositoryProvider).value;
    final daysLeft = DocumentRepository.daysLeftInTrash(doc);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 2, 10),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 56,
                height: 74,
                child: ColoredBox(
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: repo == null
                      ? null
                      : Image.file(
                          repo.thumbnailOf(doc),
                          key: ValueKey('${doc.id}-${doc.updatedAt.millisecondsSinceEpoch}'),
                          fit: BoxFit.cover,
                          cacheWidth: 168,
                          errorBuilder: (context, error, stack) => const Icon(Icons.broken_image_outlined),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(doc.name, style: theme.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  Text(
                    '${l10n.editorPages(doc.pageCount)} · ${Formatters.fileSize(doc.sizeBytes, locale)}',
                    style: theme.textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    l10n.trashDaysLeft(daysLeft),
                    // Red only when the end is near.
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: daysLeft <= 7 ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: l10n.restore,
              icon: const Icon(Icons.restore_from_trash_outlined),
              onPressed: () => DocumentActions.restoreFromTrash(context, ref, doc),
            ),
            IconButton(
              tooltip: l10n.deleteForever,
              icon: const Icon(Icons.delete_forever_outlined),
              color: theme.colorScheme.error,
              onPressed: () => DocumentActions.deleteForever(context, ref, doc),
            ),
          ],
        ),
      ),
    );
  }
}
