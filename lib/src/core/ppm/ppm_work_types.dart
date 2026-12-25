/// What counts as work in a project — the server's one list
/// (`fn_ppm_work_types`): an epic is a container; story, task, bug and the work
/// package of an R&D project (`is_paketi`) are items; a sub-task hangs below
/// one. Hours can be booked on each of them.
///
/// A constant, as on the web (`PPM_WORK_TYPES`): a server without the function
/// takes hours on every record already.
const Set<String> kPpmWorkTypes = {
  'epic',
  'story',
  'task',
  'bug',
  'is_paketi',
  'sub_task',
};
