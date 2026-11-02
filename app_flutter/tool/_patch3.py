import pathlib
p = pathlib.Path(r"D:\vibe_coding\my_web\app_flutter\lib\sync\sync_settings.dart")
t = p.read_text(encoding="utf-8")
t = t.replace("    this.passphrase = '',", "    this.recoveryCode = '',")
t = t.replace("""  /// The shared secret. Two devices that type the same phrase derive the same keys;
  /// it is not the WebDAV password and is never sent to the server.
  final String passphrase;""", """  /// The 12-word recovery code the desktop client shows when the vault is created.
  ///
  /// This is the only credential that produces the vault's master key — the phone
  /// must accept the *same* code the desktop printed, otherwise it derives a different
  /// key and can never read the desktop's files. It never leaves the device.
  final String recoveryCode;""")
t = t.replace("""    String? passphrase,
    String? deviceId,
  }) =>""", """    String? recoveryCode,
    String? deviceId,
  }) =>""")
t = t.replace("        passphrase: passphrase ?? this.passphrase,", "        recoveryCode: recoveryCode ?? this.recoveryCode,")
t = t.replace("        'passphrase': passphrase,", "        'recoveryCode': recoveryCode,")
t = t.replace("        passphrase: json['passphrase'] as String? ?? '',", "        recoveryCode: json['recoveryCode'] as String? ?? '',")
t = t.replace("  bool get canSync => isComplete && passphrase.trim().isNotEmpty;", "  bool get canSync =>\n      isComplete && recoveryCode.trim().isNotEmpty;")
p.write_text(t, encoding="utf-8", newline="\n")
print(t.count("recoveryCode"), "occurrences")
