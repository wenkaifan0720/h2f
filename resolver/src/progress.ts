// (M6) what the resolver is doing now, and since when: the batch's idle watchdog (cli.ts, --idle-timeout) fails a page
// that makes no progress for that long and names the step it stopped in
export const progress = { step: "start", at: Date.now() };
export function beat(step: string) {
  progress.step = step;
  progress.at = Date.now();
}
