// The two facts a run is about: where the site is served (BASE_URL) and which commit it must
// serve (EXPECTED_SHA). Both come from the caller (verify.yml, or a person running it locally);
// neither has a default, so a run never judges a site it was not pointed at.

function required(name: string): string {
  const value = process.env[name]?.trim();
  if (!value) {
    throw new Error(
      `${name} is not set. Run with BASE_URL=<site url ending in /> ` +
        'EXPECTED_SHA=<40-hex commit the site must serve> (see e2e/README.md).',
    );
  }
  return value;
}

/** The site root, always ending in `/` (https://korczis.github.io/sig/ in production). */
export function baseUrl(): string {
  const raw = required('BASE_URL');
  const url = new URL(raw);
  if (!url.pathname.endsWith('/')) url.pathname += '/';
  url.search = '';
  url.hash = '';
  return url.toString();
}

/** The commit production must serve, lower-case 40-hex. */
export function expectedSha(): string {
  const sha = required('EXPECTED_SHA').toLowerCase();
  if (!/^[0-9a-f]{40}$/.test(sha)) {
    throw new Error(`EXPECTED_SHA must be a 40-hex commit sha, got "${sha}"`);
  }
  return sha;
}

/** An absolute URL for a path relative to the site root ("wasm/", "api/openapi.json"). */
export function site(path = ''): string {
  return new URL(path.replace(/^\//, ''), baseUrl()).toString();
}
