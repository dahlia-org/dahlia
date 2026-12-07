/** Pi's process-only overlay avoids old auth.json OAuth entries shadowing the app's per-request token resolver. */
export async function useBridgedCredentials(runtime: any, providers: readonly string[]) {
  for (const provider of providers) await runtime.setRuntimeApiKey(provider, "dahlia-bridge");
}
