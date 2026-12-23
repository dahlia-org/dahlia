type Field<Value> = {schema: Record<string, unknown>; read: (input: unknown) => Value};
type Fields = Record<string, Field<unknown>>;
type Values<Shape extends Fields> = {[Key in keyof Shape]: ReturnType<Shape[Key]["read"]>};

export const summaryByteLimit = 256 * 1024;

function invalid(): never { throw new Error("Invalid structured summary"); }

function object<Required extends Fields, Extra extends Fields = {}>(required: Required, extra?: Extra): Field<Values<Required> & Partial<Values<Extra>>> {
  const fields: Fields = {...required, ...extra};
  const properties = Object.fromEntries(Object.entries(fields).map(([key, field]) => [key, field.schema]));
  return {
    schema: {type:"object", properties, required:Object.keys(required), additionalProperties:false},
    read(input) {
      if (!input || typeof input !== "object" || Array.isArray(input)) invalid();
      if (Object.keys(input).some(key => !Object.hasOwn(fields, key))) invalid();
      const values: Record<string, unknown> = {};
      for (const [key, field] of Object.entries(fields)) {
        if (Object.hasOwn(input, key)) values[key] = field.read((input as Record<string, unknown>)[key]);
        else if (Object.hasOwn(required, key)) invalid();
      }
      return values as Values<Required> & Partial<Values<Extra>>;
    },
  };
}

function array<Value>(field: Field<Value>, maxItems?: number): Field<Value[]> {
  return {
    schema: {type:"array", items:field.schema, maxItems},
    read(input) {
      if (!Array.isArray(input) || maxItems !== undefined && input.length > maxItems) invalid();
      return input.map(field.read);
    },
  };
}

function choice<const Values extends readonly (string | number)[]>(...values: Values): Field<Values[number]> {
  return {schema:{type:typeof values[0] === "string" ? "string" : "integer", enum:values},
    read: input => values.find(value => value === input) ?? invalid()};
}

function stringField(pattern?: RegExp, maxLength?: number): Field<string> {
  return {schema:{type:"string", pattern:pattern?.source, maxLength}, read(input) {
    if (typeof input !== "string" || input.includes("\0") || pattern && !pattern.test(input) || maxLength && input.length > maxLength) invalid();
    return input;
  }};
}

const text = stringField();
const id = stringField(/^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$/);
const count: Field<number> = {schema:{type:"integer", minimum:0},
  read: input => typeof input === "number" && Number.isSafeInteger(input) && input >= 0 ? input : invalid()};
const checked: Field<boolean> = {schema:{type:"boolean"}, read: input => typeof input === "boolean" ? input : invalid()};
const reference = {transcript_ref:stringField(/^\d{2,}:[0-5]\d:[0-5]\d$/)};
const content = object({text}, reference);
const items = array(content);
const blocks = {
  paragraph:object({id, type:choice("paragraph"), content}),
  quote:object({id, type:choice("quote"), content}),
  bulleted_list:object({id, type:choice("bulleted_list"), items}),
  numbered_list:object({id, type:choice("numbered_list"), items}),
  checklist:object({id, type:choice("checklist"), items:array(object({text, checked}, reference))}),
  code:object({id, type:choice("code"), language:text, content}),
  heading:object({id, type:choice("heading"), level:choice(1, 2, 3, 4, 5, 6), content}),
  image:object({id, type:choice("image"), screenshot_id:stringField(/^\S+$/, 256), content}),
  table:object({id, type:choice("table"), headers:items, rows:array(items)}),
};

export type SummaryBlock = ReturnType<(typeof blocks)[keyof typeof blocks]["read"]>;
export type SummaryText = ReturnType<typeof content.read>;
const block: Field<SummaryBlock> = {
  schema:{oneOf:Object.values(blocks).map(field => field.schema)},
  read(input) {
    if (!input || typeof input !== "object" || !("type" in input) || typeof input.type !== "string" || !Object.hasOwn(blocks, input.type)) invalid();
    const value = blocks[input.type as keyof typeof blocks].read(input);
    if (value.type === "table" && (!value.headers.length || value.rows.some(row => row.length !== value.headers.length))) invalid();
    return value;
  },
};

const reasoning = object({}, {effort:text, summary:text});
const usage = object({}, {input_tokens:count, output_tokens:count, total_tokens:count,
  input_tokens_details:object({}, {cached_tokens:count}), output_tokens_details:object({}, {reasoning_tokens:count})});
const metadata = object({
  generatedBy:choice("server", "local_codex"), inputTypes:array(text), request:object({}, {model:text, reasoning}),
}, {detailLevel:text, outputLanguage:text, response:object({}, {id:text, model:text, reasoning, usage,
  created_at:{schema:{type:"number"}, read:(input: unknown) => typeof input === "number" && Number.isFinite(input) ? input : invalid()}})});
const document = object({
  schema_version:choice(3), title:stringField(/^[^\r\n]*$/, 120), sections:array(object({id, heading:text, blocks:array(block, 500)}), 200),
}, {
  description:stringField(/^[^\r\n]*$/, 240), tags:array(stringField(/^[^\r\n]+$/, 120), 100),
  action_items:array(object({title:text, assignee:text})), metadata,
});

export type SummaryDocument = ReturnType<typeof document.read>;
export const summaryDocumentSchema = document.schema;

export function readSummaryDocument(input: unknown): SummaryDocument {
  if (!input || new TextEncoder().encode(JSON.stringify(input)).length > summaryByteLimit) invalid();
  const value = document.read(input);
  if (value.tags?.some(tag => !tag.trim())) invalid();
  const sections = new Set<string>();
  const blocks = new Set<string>();
  for (const section of value.sections) {
    section.id = section.id.toLowerCase();
    if (sections.has(section.id)) invalid();
    sections.add(section.id);
    for (const block of section.blocks) {
      block.id = block.id.toLowerCase();
      if (blocks.has(block.id)) invalid();
      blocks.add(block.id);
    }
  }
  return value;
}
