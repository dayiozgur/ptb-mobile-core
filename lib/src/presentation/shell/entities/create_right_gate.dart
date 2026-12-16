import 'package:flutter/material.dart';

import '../../../core/di/service_locator.dart';
import '../../../core/ppm/project_create_right_service.dart';
import '../../widgets/feedback/app_loading_indicator.dart';
import '../../widgets/feedback/app_no_access_view.dart';

/// One question for every place that offers "create": may the person create a
/// record of [typeCode]? See [ProjectCreateRightService].
Future<bool> mayCreateRecord(String? typeCode) {
  if (!ProjectCreateRightService.guards(typeCode)) return Future.value(true);
  if (!sl.isRegistered<ProjectCreateRightService>()) {
    return Future.value(false); // no service, no answer: closed
  }
  return sl<ProjectCreateRightService>().mayCreate(typeCode);
}

/// Shows [child] only when the person may create a record of [typeCode]; else
/// the existing calm "no permission" state ([AppNoAccessView]) instead of a
/// form. Any type but `project` shows [child] at once, without a question.
class CreateRightGate extends StatefulWidget {
  final String typeCode;
  final Widget child;

  /// False (edit mode): the gate steps aside.
  final bool enabled;

  const CreateRightGate({
    super.key,
    required this.typeCode,
    required this.child,
    this.enabled = true,
  });

  @override
  State<CreateRightGate> createState() => _CreateRightGateState();
}

class _CreateRightGateState extends State<CreateRightGate> {
  Future<bool>? _right;

  bool get _guarded =>
      widget.enabled && ProjectCreateRightService.guards(widget.typeCode);

  @override
  void initState() {
    super.initState();
    if (_guarded) _right = mayCreateRecord(widget.typeCode);
  }

  @override
  Widget build(BuildContext context) {
    if (!_guarded) return widget.child;
    return FutureBuilder<bool>(
      future: _right,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const AppListSkeleton(itemCount: 3, showTrailing: false);
        }
        if (snap.data == true) return widget.child;
        return const Center(child: AppNoAccessView());
      },
    );
  }
}
