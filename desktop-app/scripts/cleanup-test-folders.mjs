/**
 * Removes the throwaway folders this workspace created on the WebDAV host
 * during real-provider checks (rs-live-*, rs-browser-*, rs-test-*).
 * Files inside are deleted depth-first; if the provider refuses to remove the
 * now-empty collection itself, that is reported and left alone.
 */
const auth = `Basic ${Buffer.from(`${process.env.RS_DAV_USER}:${process.env.RS_DAV_PASS}`).toString('base64')}`;
const headers = { authorization: auth, 'x-rs-upstream': process.env.RS_DAV_URL };
const relay = `${process.env.RS_RELAY}/dav`;

async function propfind(path, depth = '1') {
  const response = await fetch(`${relay}/${path}`, { method: 'PROPFIND', headers: { ...headers, depth } });
  if (!response.ok) return [];
  const xml = await response.text();
  return [...xml.matchAll(/<d:href>([^<]*)<\/d:href>/g)]
    .map((match) => decodeURIComponent(match[1]).replace(/^\/dav\/?/, '').replace(/\/$/, ''))
    .filter((href) => href && href !== path);
}

async function remove(path) {
  const response = await fetch(`${relay}/${path}`, { method: 'DELETE', headers });
  return response.status;
}

const roots = process.argv.slice(2).filter((arg) => !arg.startsWith('--'));
if (roots.length === 0) {
  process.stderr.write('usage: node scripts/cleanup-test-folders.mjs <folder> [folder...]\n');
  process.exit(2);
}

for (const root of roots) {
  const children = await propfind(root);
  let removed = 0;
  let failed = 0;
  for (const child of children) {
    const status = await remove(child);
    if ([200, 204, 404].includes(status)) removed += 1;
    else failed += 1;
    process.stdout.write(`  DELETE ${child} -> ${status}\n`);
  }
  const rootStatus = await remove(root);
  process.stdout.write(`${root}: removed ${removed} entr(ies), ${failed} failed; folder -> ${rootStatus}${rootStatus === 403 ? ' (provider keeps the empty folder)' : ''}\n`);
}
