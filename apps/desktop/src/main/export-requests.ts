import type { ExportRequests } from "../contract/library";
import type { Handlers } from "../contract/request";
import { imageFormat } from "../contract/screenshot-format";
import type { Store } from "../storage/store";
import { writeExport, type ExportFile } from "../platform/export";
import type { canvasImages } from "./canvas-image";
import { exportText } from "./library";
import { summaryExportRequests, type SummaryFileServices } from "./summary-export";

type Services = SummaryFileServices & {
  store: Pick<Store,"documents"|"details"|"imageBytes"|"requireImageVersion">;
  snapshotCanvas: ReturnType<typeof canvasImages>;
  png: (jpeg: Uint8Array) => Promise<Uint8Array>;
  clipboardWriteText: (text: string) => void;
  clipboardWriteImage: (png: Uint8Array) => void;
  copySummary: (data:Required<ExportRequests["copySummary"]["params"]>) => void | Promise<void>;
};

export function exportRequests(services: Services): Handlers<ExportRequests> {
  const {store, snapshotCanvas, png, copySummary} = services;

  async function save(prepare: () => ExportFile | Promise<ExportFile>) {
    const path = await writeExport(await services.chooseDirectory(), prepare);
    if (!path) return false;
    services.showItemInFolder(path);
    return true;
  }

  return {
    ...summaryExportRequests(services),
    copy: input => services.clipboardWriteText(exportText(store, input)),
    copySummary: ({html,markdown})=>{
      if (typeof markdown!=="string" || !markdown.trim()) throw new Error("コピーする要約の内容または長さを確認してください。");
      if (html===undefined) return services.clipboardWriteText(markdown);
      return copySummary({html,markdown});
    },
    saveExport: input => {
      const data = exportText(store, input);
      const title = store.details(input.id).meeting!.title;
      return save(() => ({title, format: input.format, data}));
    },
    exportImage: async input => {
      const bytes=()=>{
        store.requireImageVersion(input);
        return store.imageBytes(input.id,input.shot);
      };
      if (!input.copy) return save(() => {
        const data = bytes();
        return {title: `Dahlia-${input.shot}`, format: imageFormat(data), data};
      });
      const image=await png(bytes());
      store.requireImageVersion(input);
      services.clipboardWriteImage(image);
      return true;
    },
    exportCanvas: async ({id, revision, copy}) => {
      async function render() {
        const image = await snapshotCanvas(id, "png", undefined, revision);
        return Buffer.from(image.data, "base64");
      }
      if (!copy) return save(async () => {
        const data = await render();
        return {title: `Canvas-${store.details(id).meeting!.title}`, format: "png", data};
      });
      services.clipboardWriteImage(await render());
      return true;
    },
  };
}
