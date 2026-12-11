import { assertServes } from './lib/revision';

// The run is pinned to the served commit: it starts only when production serves EXPECTED_SHA.
// verify.yml waits for Pages to propagate before the suite starts; this check does not wait.
export default async function globalSetup(): Promise<void> {
  const served = await assertServes('start');
  console.log(`revision pin (start): production serves ${served}`);
}
