import 'dart:js_interop';
@JS('hrSetPending')
external void _setPending(bool value);
@JS('hrSetDraft')
external void _setDraft(bool value);
// flutter_test's synthetic HTML does not include the production bootstrap script.
void setPendingGuard(bool value){try{_setPending(value);}catch(_){}}
void setDraftGuard(bool value){try{_setDraft(value);}catch(_){}}
