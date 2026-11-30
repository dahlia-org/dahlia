// Lucide's icon data for the Canvas page. A separate script, so the surface script stays small and only the Canvas
// page loads the icons. `canvas.ts` reads it by name; nothing is fetched.
import { icons } from "lucide";

(globalThis as unknown as { dahliaCanvasIcons: typeof icons }).dahliaCanvasIcons = icons;
