export function createLatestRequest() {
  let version = 0;
  return {
    cancel: () => { version++; },
    async run<Value>(load: () => Promise<Value>, commit: (value: Value) => void, fail: (reason: unknown) => void) {
      const pending = ++version;
      try {
        const value = await load();
        if (pending === version) commit(value);
      } catch (reason) {
        if (pending === version) fail(reason);
      }
    },
  };
}
