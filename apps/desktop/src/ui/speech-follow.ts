type Viewport = Pick<HTMLElement, "scrollTop" | "scrollHeight" | "clientHeight">;

export function speechFollow(view: Viewport, hold: () => void) {
  let bottom = 0;
  let paused = false;

  function reading() {
    if (paused || !view.clientHeight) return paused;
    const end = Math.max(0, view.scrollHeight - view.clientHeight);
    if (view.scrollTop < Math.min(bottom, end) - 20) {
      paused = true;
      hold();
    }
    return paused;
  }

  function showLatest() {
    if (paused || !view.clientHeight) return;
    bottom = Math.max(0, view.scrollHeight - view.clientHeight);
    view.scrollTop = bottom;
  }

  function align() {
    if (!reading()) showLatest();
  }

  return {reading, align, showLatest};
}
