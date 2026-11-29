import 'dart:io';

/// The SNI mimic / MITM bridge is only wired up on Windows in this baseline.
bool get sniEnabled => Platform.isWindows;
