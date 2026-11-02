import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/sync/sync_engine.dart';

void main() {
  test('a multistatus body is read into the file names it holds', () {
    // The shape a WebDAV server answers with: the collection itself, then two
    // files. The prefixes are the ones Nutstore uses.
    const xml = '''
<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/remindsync/presence/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/remindsync/presence/ABCDEF.bin</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>128</d:getcontentlength></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/remindsync/presence/GHIJKL.bin</d:href>
    <d:propstat><d:prop><d:resourcetype/></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
</d:multistatus>
''';

    expect(parseDavNames(xml, 'presence'), ['ABCDEF.bin', 'GHIJKL.bin']);
  });

  test('a body without a namespace prefix is read the same way', () {
    const xml = '''
<?xml version="1.0" encoding="utf-8"?>
<multistatus xmlns="DAV:">
  <response>
    <href>https://dav.example.com/dav/root/presence/ONE.bin</href>
    <propstat><prop><resourcetype/></prop></propstat>
  </response>
</multistatus>
''';

    expect(parseDavNames(xml, 'presence'), ['ONE.bin']);
  });

  test('an empty collection has no files', () {
    const xml = '''
<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/remindsync/presence/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
</d:multistatus>
''';

    expect(parseDavNames(xml, 'presence'), isEmpty);
  });
}
