import pathlib
p = pathlib.Path(r"D:\vibe_coding\my_web\app_flutter\lib\sync\vault.dart")
t = p.read_text(encoding="utf-8")
t = t.replace("        salt: base64.decode(json['salt'] as String? ?? ''),", "        salt: decodeSodiumBase64(json['salt'] as String? ?? ''),")
t = t.replace("        nonce: base64.decode(json['nonce'] as String? ?? ''),", "        nonce: decodeSodiumBase64(json['nonce'] as String? ?? ''),")
t = t.replace("        ciphertext: base64.decode(json['ciphertext'] as String? ?? ''),", "        ciphertext: decodeSodiumBase64(json['ciphertext'] as String? ?? ''),")
p.write_text(t, encoding="utf-8", newline="\n")

q = pathlib.Path(r"D:\vibe_coding\my_web\app_flutter\test\vault_test.dart")
u = q.read_text(encoding="utf-8")
u = u.replace("""  test('base64 in the vault decodes to the bytes the wire format expects', () {
    final vault = VaultFile.parse(vaultJson);
    final wrap = vault.recoveryWrap!;
    expect(base64.encode(wrap.ciphertext), '7ytI-P2Z5jTEHnCe0xPBYW6OaQ8FDuoqogjMgFXiZzpfJ8pJU7nFdg');
    expect(wrap.nonce, isEmpty); // AES-KW carries no nonce
  });""", """  test('URL-safe unpadded base64 decodes to the wrapped bytes', () {
    final vault = VaultFile.parse(vaultJson);
    final wrap = vault.recoveryWrap!;
    // The stored form is the URL-safe, unpadded variant libsodium emits.
    expect(toHex(wrap.ciphertext), wrappedHex);
    expect(wrap.nonce, isEmpty); // AES-KW carries no nonce
    expect(wrap.kdf!.salt, hasLength(16));
  });""")
q.write_text(u, encoding="utf-8", newline="\n")
print("ok")
