import { Plus, X } from "lucide-react";
import { conditionLimit, conditionOperators, conditionValueLimit, type TriggerCondition } from "../../contract/trigger-conditions";
import { translate } from "../language";

const fieldNames={channel:"チャンネル",sender:"送信者",text:"本文",subject:"件名",body:"本文",title:"会議名",participant:"参加者"} as const;
const operators={contains:"含む",equals:"等しい",excludes:"含まない",startsWith:"次で始まる"} as const;

export function conditionLabel({field,operator,value}:TriggerCondition<keyof typeof fieldNames>) {
  return [translate(fieldNames[field]),translate(operators[operator]),JSON.stringify(value)].join(" ");
}

export function TriggerConditions<Field extends keyof typeof fieldNames>({fields,defaultField,conditions,change}:{
  fields:readonly Field[]; defaultField:Field; conditions:TriggerCondition<Field>[]; change:(conditions:TriggerCondition<Field>[])=>void;
}) {
  function update(index:number,patch:Partial<TriggerCondition<Field>>) {
    change(conditions.map((row,i)=>i===index ? {...row,...patch} : row));
  }
  return <>
    {conditions.map(({field,operator,value},index)=><div className="trigger-condition" key={index}>
      <select aria-label={translate("条件の項目")} value={field} onChange={event=>update(index,{field:fields[event.target.selectedIndex]})}>
        {fields.map(key=><option value={key} key={key}>{translate(fieldNames[key])}</option>)}</select>
      <select aria-label={translate("演算子")} value={operator} onChange={event=>update(index,{operator:conditionOperators[event.target.selectedIndex]})}>
        {conditionOperators.map(key=><option value={key} key={key}>{translate(operators[key])}</option>)}</select>
      <input aria-label={translate("条件の値")} value={value} maxLength={conditionValueLimit}
        placeholder={field==="channel" ? "#team" : translate(field==="participant" ? "名前またはメールアドレス" : "条件の値")}
        onChange={event=>update(index,{value:event.target.value})}/>
      <button type="button" className="icon" aria-label={translate("条件を削除")} onClick={()=>change(conditions.filter((_,i)=>index!==i))}><X/></button>
    </div>)}
    <button type="button" className="quiet" disabled={conditions.length>=conditionLimit}
      onClick={()=>change([...conditions,{field:defaultField,operator:"contains",value:""}])}><Plus/>{translate("条件を追加")}</button>
  </>;
}
