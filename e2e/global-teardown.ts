import { assertServes } from './lib/revision';

// The run is void when production moved during it: the pages it judged may belong to two
// commits. A throw here fails the run (non-zero exit) after every test reported.
export default async function globalTeardown(): Promise<void> {
  const served = await assertServes('end');
  console.log(`revision pin (end): production still serves ${served}`);
}
