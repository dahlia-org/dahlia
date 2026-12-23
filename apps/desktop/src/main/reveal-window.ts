type WindowControls = {
  isMinimized(): boolean;
  unminimize(): void;
  show(): void;
};

export function revealWindow(window: WindowControls) {
  if (window.isMinimized()) window.unminimize();
  window.show();
}
