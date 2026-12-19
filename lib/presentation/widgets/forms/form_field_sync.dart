import 'package:flutter/widgets.dart';

// Rules for applying an external model update to an open edit form.
//
// The parent hands an edit form a new model instance whenever anything in
// the content state changes: a reorder renumbers `level_order`, a bulk add
// touches the level, undo restores an older tree. Resetting every field to
// the new model on each of those silently wiped what the user had typed
// while the "unsaved draft" flag stayed on.
//
// A field is overwritten only when the model changed that field AND the
// field still shows the previous model value (the user has not edited it).
// A model for a different record ([sameRecord] false) resets every field.

/// Applies [next] to [controller] when the model changed this field and the
/// user has not edited it. Returns whether the controller text changed.
bool syncTextFromModel(
  TextEditingController controller, {
  required String previous,
  required String next,
  bool sameRecord = true,
}) {
  if (!sameRecord) {
    if (controller.text == next) return false;
    controller.text = next;
    return true;
  }
  if (previous == next || controller.text != previous) return false;
  controller.text = next;
  return true;
}

/// Same rule as [syncTextFromModel] for a non-text form value: returns the
/// value the form should hold after the model moved from [previous] to
/// [next] while the form held [current].
T syncValueFromModel<T>({
  required T current,
  required T previous,
  required T next,
  bool sameRecord = true,
}) {
  if (!sameRecord) return next;
  if (previous == next || current != previous) return current;
  return next;
}
