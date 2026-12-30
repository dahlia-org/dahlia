export const conditionOperators=["contains","equals","excludes","startsWith"] as const;
export const conditionLimit=16;
export const conditionValueLimit=512;
export type TriggerCondition<Field extends string>={field:Field;operator:typeof conditionOperators[number];value:string};

export function checkedConditions<Field extends string>(fields:readonly Field[],input:unknown,invalid:()=>never):TriggerCondition<Field>[] | undefined {
  if (input===undefined) return;
  if (!Array.isArray(input) || input.length>conditionLimit) return invalid();
  if (!input.length) return;
  return input.map(condition=>{
    if (!condition || !fields.includes(condition.field) || !conditionOperators.includes(condition.operator) ||
        typeof condition.value!=="string" || !condition.value.trim() || condition.value.length>conditionValueLimit) return invalid();
    return {field:condition.field,operator:condition.operator,value:condition.value.trim()};
  });
}
