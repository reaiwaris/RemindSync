import pathlib
p = pathlib.Path(r"D:\vibe_coding\my_web\app_flutter\lib\ui\settings_screen.dart")
t = p.read_text(encoding="utf-8")
old_field = """  /// 同步口令：两端必须填一样的内容，它决定主密钥，不会发给网盘。
  final TextEditingController _passphrase = TextEditingController();"""
new_field = """  /// 电脑端创建保险库时显示的 12 词恢复码。手机必须填同一串，才能推导出同一个
  /// 主密钥；它只在本机使用，不会上传。
  final TextEditingController _recovery = TextEditingController();"""
assert old_field in t
t = t.replace(old_field, new_field)
t = t.replace("    _passphrase.text = saved.passphrase;", "    _recovery.text = saved.recoveryCode;")
t = t.replace("    _passphrase.dispose();", "    _recovery.dispose();")
t = t.replace("        passphrase: _passphrase.text.trim(),", "        recoveryCode: _recovery.text.trim(),")
old_ui = """        _WhiteField(
          controller: _passphrase,
          hint: '同步口令（两端必须一致）',
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
          obscureText: true,
        ),"""
new_ui = """        _WhiteField(
          controller: _recovery,
          hint: '恢复码（电脑端显示的 12 个单词）',
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
        ),"""
assert old_ui in t
t = t.replace(old_ui, new_ui)
t = t.replace("'填写你自己的网盘地址，数据加密后存进去。口令决定密钥，不会上传。'", "'恢复码来自电脑端「创建保险库」时显示的一串 12 个单词，本机不上传。'")
p.write_text(t, encoding="utf-8", newline="\n")
print("ok")
