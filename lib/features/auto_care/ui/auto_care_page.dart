import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/widgets.dart';
import 'auto_care_card.dart';
import 'auto_care_controller.dart';

/// Auto Care screen replacing the legacy Automation screen.
class AutoCarePage extends StatefulWidget {
  /// Creates an [AutoCarePage].
  const AutoCarePage({
    this.controller,
    super.key,
  });

  /// Controller managing Auto Care switches and runs.
  final AutoCareController? controller;

  @override
  State<AutoCarePage> createState() => _AutoCarePageState();
}

class _AutoCarePageState extends State<AutoCarePage> {
  @override
  void initState() {
    super.initState();
    final ctrl = widget.controller;
    if (ctrl != null && !ctrl.isInitialized) {
      unawaited(ctrl.initialize());
    }
  }

  @override
  void didUpdateWidget(covariant AutoCarePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller &&
        widget.controller != null &&
        !widget.controller!.isInitialized) {
      unawaited(widget.controller!.initialize());
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller == null) {
      return const Padding(
        padding: EdgeInsets.all(AppSpacing.xl),
        child: EmptyState(
          icon: Icons.auto_awesome_outlined,
          title: 'Auto Care unavailable',
          description: 'No Auto Care controller is connected.',
        ),
      );
    }

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        return SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Auto Care', style: theme.textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Optional quiet background care — no schedule builder needed.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.lg),
              if (controller.statusMessage != null) ...[
                AppCard(
                  title: 'Auto Care status',
                  child: Row(
                    children: [
                      Expanded(child: Text(controller.statusMessage!)),
                      TextButton(
                        onPressed: controller.clearMessages,
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              if (controller.errorMessage != null) ...[
                AppCard(
                  title: 'Auto Care error',
                  child: Row(
                    children: [
                      Expanded(child: Text(controller.errorMessage!)),
                      TextButton(
                        onPressed: controller.clearMessages,
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              if (controller.isLoading && !controller.isInitialized)
                const Center(child: CircularProgressIndicator())
              else
                AutoCareCard(controller: controller),
            ],
          ),
        );
      },
    );
  }
}
