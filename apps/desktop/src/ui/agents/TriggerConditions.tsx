import { For } from "solid-js";
import { Plus, X } from "@lucide/solid";
import { conditionLimit, conditionOperators, conditionValueLimit, type TriggerCondition } from "../../contract/trigger-conditions";
import { translate } from "../language-core";
import { fieldNames, operators } from "./trigger-labels";

export function TriggerConditions<Field extends keyof typeof fieldNames>(props:{
  fields:readonly Field[]; defaultField:Field; conditions:TriggerCondition<Field>[]; change:(conditions:TriggerCondition<Field>[])=>void;
}) {
  const {change}=props;
  function update(index:number,patch:Partial<TriggerCondition<Field>>) {
    change(props.conditions.map((row,i)=>i===index ? {...row,...patch} : row));
  }
  return <>
    <For each={props.conditions} keyed={false}>{(row,index)=><div class="trigger-condition">
      <select aria-label={translate("条件の項目")} value={row().field} onChange={event=>update(index,{field:props.fields[event.currentTarget.selectedIndex]})}>
        {props.fields.map(key=><option value={key}>{translate(fieldNames[key])}</option>)}</select>
      <select aria-label={translate("演算子")} value={row().operator} onChange={event=>update(index,{operator:conditionOperators[event.currentTarget.selectedIndex]})}>
        {conditionOperators.map(key=><option value={key}>{translate(operators[key])}</option>)}</select>
      <input aria-label={translate("条件の値")} value={row().value} maxlength={conditionValueLimit}
        placeholder={row().field==="channel" ? "#team" : translate(row().field==="participant" ? "名前またはメールアドレス" : "条件の値")}
        onInput={event=>update(index,{value:event.currentTarget.value})}/>
      <button type="button" class="icon" aria-label={translate("条件を削除")} onClick={()=>change(props.conditions.filter((_,i)=>index!==i))}><X/></button>
    </div>}</For>
    <button type="button" class="quiet" disabled={props.conditions.length>=conditionLimit}
      onClick={()=>change([...props.conditions,{field:props.defaultField,operator:"contains",value:""}])}><Plus/>{translate("条件を追加")}</button>
  </>;
}
