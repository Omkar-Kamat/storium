import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

/// Placeholder Media Review screen for swipe and drag-and-drop sorting.
class MediaReviewPage extends StatelessWidget {
  /// Creates the [MediaReviewPage].
  const MediaReviewPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Media Review',
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Sort photos, videos, and audio locally using swipe review and drag-and-drop.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.lg),
          const AppCard(
            child: EmptyState(
              icon: Icons.photo_library_outlined,
              title: 'No media folders selected',
              description:
                  'Choose a local folder in a future step to begin reviewing and organizing your media.',
              actionLabel: 'Select Folder Coming Soon',
            ),
          ),
        ],
      ),
    );
  }
}
