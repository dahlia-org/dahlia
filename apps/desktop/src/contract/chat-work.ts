// ':' keeps this marker outside the tool-name alphabet.
export const thinkingStep=":thinking";

export type ChatWork = {
  attempt:string;
  status:"answered"|"failed"|"cancelled"|"interrupted";
  duration?:number;
  count:number;
};

export type LiveWork = {count:number;revision:number};
export type NoticeWork = ChatWork & {started:number};
export type NoticeWorkPage = {items:NoticeWork[];next?:string};
export type OperationStatus = "running"|"completed"|"declined"|"failed"|"interrupted";
export type OperationFields = Record<string,string|number|boolean>;
export type OperationSummary = {input?:OperationFields;output?:OperationFields;excerpt?:string;truncated?:boolean};
export type ChatOperation = OperationSummary & {position:number;name:string;status:OperationStatus;started?:number};
export type OperationPage = {items:ChatOperation[];before?:number;nextBefore?:number};
