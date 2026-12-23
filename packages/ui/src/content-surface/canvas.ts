import { compileCanvas } from "@mats16/kumu/canvas";
import { mountCanvasViewer, renderCanvasToSvg, type CanvasLayout, type CanvasViewer } from "@mats16/kumu/viewer";
import { loadAssets } from "./kumu-assets";

async function build(source: string, layoutControls = false) {
  const { canvas, diagnostics, layoutControls: controls } = await compileCanvas(
    JSON.parse(source) as Record<string, unknown>, { layoutControls },
  );
  if (!canvas) throw new Error(diagnostics[0]?.message ?? "Canvas compilation failed");
  return { canvas, layoutControls: controls };
}

function install(root: HTMLElement) {
  const assets = loadAssets(root.dataset.assets ?? "./");
  let viewer: CanvasViewer | undefined;
  let selection: CanvasLayout | undefined;
  let current: Awaited<ReturnType<typeof build>> | undefined;

  const api = {
    async apply({ source, reset }: { source: string; reset: boolean }) {
      if (reset) {
        viewer?.destroy();
        viewer = undefined;
        selection = undefined;
        current = undefined;
      }
      try {
        const [input, options] = await Promise.all([build(source, true), assets]);
        const controls = input.layoutControls;
        if (controls) {
          // Keep the chosen view across edits without changing the saved graph.
          if (selection) {
            try {
              input.canvas = await controls.resolve(selection);
            } catch {
              // An edit can turn a tree into a graph that requires flow.
              selection = undefined;
            }
          }
          input.layoutControls = {
            ...controls, ...selection,
            async resolve(layout) {
              const scene = await controls.resolve(layout);
              if (current === input) selection = layout;
              return scene;
            },
          };
        }
        current = input;
        if (viewer) viewer.update(input);
        else viewer = mountCanvasViewer(root, input, { ...options, hideLogo: true });
        await viewer.ready;
      } catch (failure) {
        viewer?.destroy();
        viewer = undefined;
        current = undefined;
        root.textContent = String(failure);
      }
    },
    async snapshot(source: string, crop: string | null) {
      const [{ canvas }, options] = await Promise.all([build(source), assets]);
      const svg = renderCanvasToSvg(canvas, { ...options, ...(crop ? { crop } : {}) });
      const image = new DOMParser().parseFromString(svg, "image/svg+xml").documentElement;
      root.replaceChildren(document.importNode(image, true));
      const board = root.querySelector("svg")!;
      await document.fonts.ready;
      await Promise.all(Array.from(board.querySelectorAll("image"), (item) => {
        const icon = new Image();
        icon.src = item.href.baseVal;
        return icon.decode();
      }));
      return [board.width.baseVal.value, board.height.baseVal.value];
    },
  };
  Object.assign(window, { dahliaCanvas: api });
  (window as unknown as { webkit?: { messageHandlers?: { canvas?: { postMessage(value: unknown): void } } } })
    .webkit?.messageHandlers?.canvas?.postMessage({ type: "ready" });
}

if (typeof document !== "undefined") install(document.getElementById("canvas")!);
