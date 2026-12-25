import '../../core/fixflow/fixflow_models.dart';
import 'fixflow_job_screen.dart';

/// The page of a ticket: [FixflowJobScreen] for the ticket [ticketId] (its id
/// or its code).
class FixflowTicketDetailScreen extends FixflowJobScreen {
  const FixflowTicketDetailScreen({
    super.key,
    required String ticketId,
    super.photoPicker,
    super.showComments,
  }) : super(entityType: FixflowConstants.ticketEntity, id: ticketId);

  String get ticketId => id;
}
