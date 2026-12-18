import '../../../data/models/question_model.dart';

/// Holds a lazy callback to build a draft [QuestionModel] from whichever
/// type-specific question sub-form is currently mounted.
class QuestionDraftController {
  QuestionModel Function()? _builder;

  void register(QuestionModel Function() builder) {
    _builder = builder;
  }

  void unregister(QuestionModel Function() builder) {
    if (_builder == builder) {
      _builder = null;
    }
  }

  QuestionModel? buildDraft() => _builder?.call();
}
