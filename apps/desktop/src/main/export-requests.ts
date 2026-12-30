import type { ExportRequests, FileOperation, FileResult } from "../contract/library";
import type { Handlers } from "../contract/request";
import { imageFormat } from "../contract/screenshot-format";
import { writeExport, type ExportFile } from "../platform/export";
import type { canvasImages } from "./canvas-image";
import { rewriteSummaryLinks } from "../storage/summary-links";
import { exportText } from "./library";
import { localFileSaves, localSelection, summaryExportRequests, type SummaryFileServices } from "./summary-export";

type Services = SummaryFileServices & {
  saves: ReturnType<typeof localFileSaves>;
  snapshotCanvas: ReturnType<typeof canvasImages>;
  clipboardWriteText: (text: string) => void;
  clipboardWriteImage: (png: Uint8Array) => void;
  copySummary: (data:Required<ExportRequests["copySummary"]["params"]>) => void | Promise<void>;
};

export function exportRequests(services: Services): Handlers<ExportRequests> {
  const {store, snapshotCanvas, png, copySummary} = services;

  async function save(prepare: (directory:string) => ExportFile | Promise<ExportFile>) {
    const selection=await services.chooseDirectory();
    const path=await services.saves.run(()=>writeExport(selection,prepare));
    if (!path) return false;
    services.showItemInFolder(path);
    return true;
  }

  return {
    ...summaryExportRequests(services,services.saves),
    copy: input => services.clipboardWriteText(exportText(store, input)),
    copySummary: ({html,markdown})=>{
      if (typeof markdown!=="string" || !markdown.trim()) throw new Error("コピーする要約の内容または長さを確認してください。");
      if (html===undefined) return services.clipboardWriteText(markdown);
      const text=rewriteSummaryLinks(markdown,()=>undefined,"text");
      return copySummary({html,markdown:text.trim() ? text : "Screenshot"});
    },
    saveExport: input => save(()=>{
      const {id,format}=input;
      const {meeting}=store.details(id);
      const title=meeting!.title;
      const page=format==="markdown" && store.documents.read({id,kind:"summary"});
      if (!page || !page.current || !store.documents.hasSummary(id,page)) return {title,format,data:exportText(store,input,"export","")};
      const selection=localSelection(store,{id,current:page.current});
      return {title,format,validate:selection.validate,
        data:async write=>exportText(store,input,"export",await selection.portable(write))};
    }),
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

export function fileTransport(handlers:Handlers<ExportRequests>,finish:(result:FileResult)=>void) {
  const {saveSummaryFile,saveExport,exportImage,exportCanvas,...other}=handlers;
  async function perform(request:FileOperation) {
    switch(request.method) {
      case "saveSummaryFile": return saveSummaryFile(request.input);
      case "saveExport": return saveExport(request.input);
      case "exportImage": return exportImage(request.input);
      case "exportCanvas": return exportCanvas(request.input);
    }
  }
  return {...other,startFileOperation(request:FileOperation & {requestId:string}) {
    const {requestId}=request;
    void perform(request).then(
      value=>finish({requestId,value}),
      error=>finish({requestId,error:String(error)}),
    );
  }};
}
