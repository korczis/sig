import { expectedSha, site } from './env';

/**
 * The commit production serves right now: `revision.txt`, fetched past every cache (a fresh
 * query string defeats the Pages CDN, `no-store` the local one).
 */
export async function servedRevision(): Promise<string> {
  const nonce = `${Date.now()}-${Math.random().toString(36).slice(2)}`;
  const url = `${site('revision.txt')}?nocache=${nonce}`;
  const response = await fetch(url, { cache: 'no-store', redirect: 'follow' });
  if (!response.ok) {
    throw new Error(`${url} answered HTTP ${response.status}; the site serves no revision`);
  }
  return (await response.text()).trim().toLowerCase();
}

/** Throws unless production serves EXPECTED_SHA; `when` names the moment in the message. */
export async function assertServes(when: 'start' | 'end'): Promise<string> {
  const expected = expectedSha();
  const served = await servedRevision();
  if (served === expected) return served;
  if (when === 'start') {
    throw new Error(
      `Revision pin failed at start: ${site('revision.txt')} serves "${served}", ` +
        `expected ${expected}. The suite judges only the commit it was asked about.`,
    );
  }
  throw new Error(
    `RUN VOID: production redeployed during the run. ${site('revision.txt')} served ` +
      `${expected} at the start and serves "${served}" now, so the results describe neither ` +
      'commit. Re-run verify for the commit production serves now.',
  );
}
