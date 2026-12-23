export async function exercisePiLaunch(
  find: (selector: string, text?: string) => Promise<HTMLElement>,
  type: (selector: string, value: string) => Promise<void>,
  waitFor: (check: () => boolean) => Promise<void>,
) {
  const page = '.settings-pages [data-category=runtime]:not([hidden])';
  const registry = `${page} [data-setting="agents.registry"] button:enabled`;
  const variables = `${page} [data-setting="agents.environment"] button:enabled`;
  const modal = `${page} .pi-launch-dialog[open]`;
  const actions = `${modal} .pi-actions button:enabled`;
  const click = async (selector: string, label?: string) => (await find(selector, label)).click();
  await click(registry, "Default registry");
  await type(`${modal} input`, "https://example.org/?query=invalid");
  await click(actions, "Save");
  await find(`${modal} [role=alert]`, "without credentials");
  await type(`${modal} input`, "https://example.org/npm");
  await click(actions, "Save");
  await click(registry, "Custom");
  if ((await find(`${modal} input`) as HTMLInputElement).value !== "https://example.org/npm/") throw new Error("Registry was not saved");
  await click(actions, "Restore default");
  await click(actions, "Cancel");
  await waitFor(() => !document.querySelector(modal));
  await click(registry, "Custom");
  await click(actions, "Restore default");
  await click(actions, "Save");
  await find(registry, "Default registry");
  await click(variables, "Configured: 0");
  await click(actions, "Add variable");
  const editor = `${modal} .pi-edit`;
  const name = `${editor} label:first-child input`;
  const value = `${editor} input[type=password]`;
  if (document.activeElement !== await find(name)) throw new Error("Variable name did not receive focus");
  await type(name, "HOME");
  await type(value, "fixture");
  await click(`${editor} .pi-save:enabled`);
  await find(`${modal} [role=alert]`, "can’t be changed");
  await type(name, "EXAMPLE_NAME");
  await click(`${editor} input[type=checkbox]:checked`);
  await find(`${editor} small`, "plain text");
  await click(`${editor} .pi-save:enabled`);
  const row = `${modal} .pi-variables li`;
  const item = await find(row, "EXAMPLE_NAME");
  if (item.scrollWidth > item.clientWidth + 1) throw new Error("Environment variable row overflows");
  await click(`${row} > button`, "Edit");
  if ((await find(`${editor} label:nth-child(2) input`) as HTMLInputElement).value !== "fixture") throw new Error("Missing value");
  await click(actions, "Cancel");
  await waitFor(() => document.activeElement?.matches(`${row} > button[aria-label]`) === true);
  await click(`${row} > button`, "Delete variable");
  await click(`${row} dialog[open] button`, "Delete variable");
  await waitFor(() => !document.querySelector(row));
  await click(actions, "Done");
  await waitFor(() => !document.querySelector(modal));
  await find(variables, "Configured: 0");
}
