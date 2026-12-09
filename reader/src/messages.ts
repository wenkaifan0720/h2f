// What the reader could not read as Chrome does, each with where it is: page.json is still written, and these say
// what in it may differ (messages.json beside it).
export type Message = { at: string; what: string };

export class Messages {
  list: Message[] = [];
  private seen = new Set<string>();
  add(at: string, what: string) {
    const k = at + "|" + what;
    if (this.seen.has(k)) return;
    this.seen.add(k);
    this.list.push({ at, what });
  }
}
