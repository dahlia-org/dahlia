// JavaScriptCore has neither console nor structuredClone, which kumu uses; the app's validator runs there.
const scope = globalThis as { console?: unknown; structuredClone?: unknown };
scope.console ??= { assert() {}, log() {}, warn() {}, error() {} };
scope.structuredClone ??= (value: unknown): unknown => JSON.parse(JSON.stringify(value)) as unknown;
