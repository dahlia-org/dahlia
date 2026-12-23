import { useCallback, useState } from "react";

export const setupSteps = ["recording", "permissions", "providers", "calendar", "review"] as const;
export type SetupStep = typeof setupSteps[number];
type Marker = SetupStep | "done";

export function setupStep(value: string | null): Marker | undefined {
  return value === "done" ? value : setupSteps.find(step => step === value);
}

export function useSetupProgress(workspace: string) {
  const key = `setup-guide:${workspace}`;
  const [marker, mark] = useState(() => {
    try { return setupStep(localStorage.getItem(key)); } catch { return undefined; }
  });
  const [failed, setFailed] = useState(false);

  const remember = useCallback((next: Marker) => {
    mark(next);
    try {
      localStorage.setItem(key, next);
      setFailed(false);
    } catch { setFailed(true); }
  }, [key]);

  const resume = marker !== "done" ? marker : undefined;
  return { resume, completed: marker === "done", remember, failed };
}

export type SetupProgress = ReturnType<typeof useSetupProgress>;
