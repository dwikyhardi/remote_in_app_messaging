/// Makes the browser ask before it closes the page while [hasChanges]. Only
/// does something in a browser. Returns a function that stops it.
void Function() guardPage(bool Function() hasChanges) => () {};
