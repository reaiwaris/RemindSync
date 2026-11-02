import pathlib
p = pathlib.Path(r"D:\vibe_coding\my_web\app_flutter\lib\sync\sync_settings.dart")
t = p.read_text(encoding="utf-8")
t = t.replace("import 'dart:convert';\nimport 'dart:io';", "import 'dart:convert';\nimport 'dart:io';\nimport 'dart:math';")
t = t.replace("""    String? root,
    String? passphrase,
  }) =>""", """    String? root,
    String? passphrase,
    String? deviceId,
  }) =>""")
t = t.replace("""        root: root ?? this.root,
        passphrase: passphrase ?? this.passphrase,
      );""", """        root: root ?? this.root,
        passphrase: passphrase ?? this.passphrase,
        deviceId: deviceId ?? this.deviceId,
      );""")
t = t.replace("""        'passphrase': passphrase,
      };""", """        'passphrase': passphrase,
        'deviceId': deviceId,
      };""")
t = t.replace("""        passphrase: json['passphrase'] as String? ?? '',
      );""", """        passphrase: json['passphrase'] as String? ?? '',
        deviceId: json['deviceId'] as String? ?? '',
      );""")
p.write_text(t, encoding="utf-8", newline="\n")
print("ok")
