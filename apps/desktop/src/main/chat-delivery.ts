import type { AssistantRequests, ChatRequest, ChatRetry } from "../contract/assistant";
import type { DisplayLanguage } from "../contract/appearance";
import { isDraftAddress } from "../contract/chat-draft";
import { defaultChatModel } from "../contract/generation-models";
import { sameChoice } from "../contract/agent-model";
import { googleDriveService } from "../contract/gateway";
import type { ModelChoice, ProviderRuntime } from "../contract/provider";
import type { ApprovalMode } from "../contract/tool-review";
import type { Handlers } from "../contract/request";
import type { Media } from "../platform/media";
import type { Store } from "../storage/store";
import { requireCanvas } from "./canvas-board";
import { chatImageBytes, prepareChatImage } from "./chat-images";
import { chatModel } from "./chat-model";
import { prepareCanvas, pinChatDestination, type ChatConnection } from "./chat-destination";
import { docsExport, previewReference } from "./references";

export type DeliveryOptions = {
  accepted: (thread:string)=>void;
  share?: ReturnType<typeof docsExport>;
  createCanvas?:boolean;
  retry?: ChatRetry;
  initialApproval?:ApprovalMode;
  draft?:string;
  choice?: ModelChoice|null;
  images?: Uint8Array[];
  beforeSend: ()=>void;
};

type Delivery = Pick<AssistantRequests,"sendChat"|"retryChat"|"shareSummary"|"createCanvas"|"prepareChatImage"|"chatImage"|"previewReference">;
type Question = Delivery["sendChat"]["params"];
type Runtime = Pick<ProviderRuntime,"models"> & ChatConnection;

export async function prepareChat(store:Pick<Store,"assistant"|"preferences"|"library">, runtime:Runtime, input:Question) {
  const {assistant}=store;
  const {thread,images}=input;
  const savedChoice=()=>input.scope==="agent" ? assistant.botModel(input.id) : thread ? assistant.threadModel(input,thread) :
    input.draft!==undefined ? assistant.draftModel({...input,thread:input.draft}) : undefined;
  const saved=savedChoice();
  const requested=input.choice===undefined ? saved : input.choice;
  const validate=pinChatDestination(store,runtime,input,requested,input.expected);
  const service=input.external && runtime.serviceSignal?.(input.external.host,input.external.service);
  const beforeSend=()=>{
    if (service?.aborted) throw new Error("接続が変更されました。送信先を確認してください。");
    validate();
  };
  const defaults=store.preferences.chatSettings();
  const destination=requested ?? defaultChatModel(defaults);
  if (requested==null && !destination.thinking && images===undefined) return {choice:requested,beforeSend};
  if (images!==undefined && (!images || /^\/(?:learn|compact)(?:\s|$)/.test(input.prompt.trimStart()))) {
    throw new Error("このコマンドには画像を添付できません。");
  }
  const bytes=images && chatImageBytes(images,destination);
  const position=thread && assistant.chatPosition(input,thread);
  const revision=input.scope==="agent" && assistant.agent(input.id).revision;
  const checked=await chatModel(runtime,destination,!!bytes);
  const current=store.preferences.chatSettings();
  if (input.scope!=="agent" && (current.provider!==defaults.provider || current.model!==defaults.model) ||
      !sameChoice(saved ?? null,savedChoice() ?? null) ||
      (thread && assistant.chatPosition(input,thread)!==position) ||
      (input.scope==="agent" && assistant.agent(input.id).revision!==revision)) {
    throw new Error("モデルの確認中に設定か会話が変わりました。送信内容を確認してください。");
  }
  return {choice:requested ? checked : requested,images:bytes,beforeSend};
}

export function chatDelivery(
  store: Pick<Store,"assistant"|"preferences"|"library"|"details"|"documents"|"requireMeeting">, runtime:Runtime, media:Pick<Media,"preview">, materializeMeeting:(id:string)=>void,
  generate:(input:ChatRequest,options:DeliveryOptions)=>Promise<string>,
  language?:()=>DisplayLanguage,
):Handlers<Delivery> {
  const {assistant}=store;
  async function send(question:Question, extra:Pick<DeliveryOptions,"share"|"retry"|"createCanvas">={}) {
    const {images,choice,expected,initialApproval,draft,...input}=question;
    if (input.thread && initialApproval!==undefined || draft!==undefined && (input.thread!==undefined || !isDraftAddress(draft))) {
      throw new Error("会話を確認してください。");
    }
    const prepared=extra.createCanvas ? await prepareCanvas(store,runtime,input.id,expected) : await prepareChat(store,runtime,question);
    prepared.beforeSend();
    if (input.scope==="agent" && draft==="") assistant.turns.requireEmptyHome(input.id);
    if (extra.createCanvas) requireCanvas(store,input.id,null);
    return new Promise<string>((resolve,reject)=>{
      void generate(input,{...extra,...prepared,initialApproval,draft,accepted:resolve}).catch(reject);
    });
  }
  return {
    prepareChatImage:({data})=>prepareChatImage(media,data),
    chatImage:input=>Buffer.from(assistant.chatImage(input)).toString("base64"),
    previewReference:input=>previewReference(store,input),
    sendChat:input=>{
      if (input.scope===undefined) materializeMeeting(input.id);
      return send(input);
    },
    retryChat:async ({id,scope,thread,position,attempt,choice,expected})=>{
      if (scope===undefined) materializeMeeting(id);
      const retry={position,attempt};
      const question=assistant.retryQuestion({id,scope},thread,retry);
      return send({id,scope,thread,prompt:question.body,choice,expected},{retry});
    },
    createCanvas:({id,prompt,expected})=>{
      store.requireMeeting(id);
      const request=language?.()==="en" ? "Create and save a Canvas diagram of this meeting’s main topics, decisions and next steps."
        : "この会議の主な話題、決定事項、次のアクションを図にまとめ、キャンバスに保存してください。";
      return send({id,expected,prompt:[request,prompt.trim()].filter(Boolean).join("\n")},{createCanvas:true});
    },
    shareSummary:({id,summary,transcript,external})=>{
      if (external?.service!==googleDriveService) throw new Error("Google Drive の MCP サービスを選択してください。");
      return send({id,external,prompt:"要約と文字起こし全文を Google ドキュメントに書き出してください。"},{share:docsExport(store,id,summary,transcript)});
    },
  };
}
