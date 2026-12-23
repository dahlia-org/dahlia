import { dlopen, type Pointer } from "bun:ffi";
import { resolve } from "node:path";

export function configureWindowControls(window: Pointer) {
  const bridge = dlopen(resolve("libDahliaWindow.dylib"), {
    configureWindowControls: {args:["ptr"], returns:"void"},
  });
  bridge.symbols.configureWindowControls(window);
}
