import ts from "typescript";
import { Database } from "bun:sqlite";
import { migrate } from "../src/storage/schema";
import { ChatIndex, sources as chat } from "../src/storage/chat-index";
import { initializeIndex, sources as search } from "../src/storage/search-schema";
import { previousCalendar, tables, restoreStatement } from "../src/storage/backups";
import { pageSize } from "../src/storage/backup-copy";
import { postingBytes } from "../src/storage/search-postings";
import { retained } from "../src/storage/agent-events";

// Enumerate correlated substitutions together, e.g. only rowid is valid for live transcripts.
type Context = Record<string,string>;
function contexts(file:string): Context[] {
  switch(file) {
    case "chat-index": return [...chat];
    case "search-schema": return search.filter(([,key])=>key==="id").flatMap(([table])=>["0","1"].map(slot=>({table,slot})));
    case "search-projection": case "search-lexicon": return [{slot:"0"},{slot:"1"}];
    case "transcript-feed": return [{live:"true"},{live:"false"}];
    case "backup-copy": return tables.map(([table,columns,filter="meeting IN (SELECT id FROM snapshot.meetings)"])=>({
      table,columns,filter,limit:String(pageSize(table)),
    }));
    case "backups": return [...tables,["meetings","id,title,created,note"],["calendar_links",previousCalendar]].map(([table,columns])=>{
      const {fields,sql}=restoreStatement(table,columns);
      return {table,columns,sql,arity:String(fields.length)};
    });
    default: return [{}];
  }
}

function expand(node:ts.Expression, checker:ts.TypeChecker, context:Context):string[] {
  const values=(arg:ts.Expression)=>expand(arg,checker,context);
  if (ts.isStringLiteralLike(node) || ts.isNumericLiteral(node)) return [node.text];
  if (node.kind===ts.SyntaxKind.NullKeyword) return [];
  if (ts.isParenthesizedExpression(node) || ts.isAsExpression(node)) return values(node.expression);
  if (ts.isConditionalExpression(node)) {
    const key=node.condition.getText();
    const test=Object.hasOwn(context,key) ? context[key] : undefined;
    return test ? values(test==="true"?node.whenTrue:node.whenFalse) : [...values(node.whenTrue),...values(node.whenFalse)];
  }
  if (ts.isTemplateExpression(node)) {
    let result=[node.head.text];
    for (const span of node.templateSpans) {
      const type=checker.getTypeAtLocation(span.expression);
      if (checker.getNonNullableType(type)!==type) throw new Error("Guard nullable SQL fragments before interpolation");
      const options=values(span.expression);
      result=result.flatMap(prefix=>options.map(value=>prefix+value+span.literal.text));
    }
    return result;
  }
  if (ts.isBinaryExpression(node) && node.operatorToken.kind===ts.SyntaxKind.PlusToken) {
    if (!(checker.getTypeAtLocation(node).flags & ts.TypeFlags.NumberLike)) throw new Error("Expected numeric addition in SQL");
    const right=values(node.right);
    return values(node.left).flatMap(a=>right.map(b=>String(Number(a)+Number(b))));
  }
  const name=node.getText();
  let symbol=checker.getSymbolAtLocation(node);
  if (symbol && symbol.flags & ts.SymbolFlags.Alias) symbol=checker.getAliasedSymbol(symbol);
  const declaration=symbol?.valueDeclaration;
  if (declaration && ts.isVariableDeclaration(declaration) && !(declaration.parent.flags & ts.NodeFlags.Const)) {
    throw new Error(`Use const for SQL expression: ${name}`);
  }
  if (Object.hasOwn(context,name)) return [context[name]];
  if (name==="postingBytes") return [String(postingBytes)];
  if (name==='retained("?1")' || name==='retained("?3")') return [retained(name.includes("1")?"?1":"?3")];
  if (declaration && ts.isVariableDeclaration(declaration) && declaration.initializer) {
    return values(declaration.initializer);
  }
  throw new Error("Unresolved SQL expression: "+name);
}

function database(file="") {
  const db=new Database(":memory:");
  migrate(db);
  for (const slot of [0,1] as const) initializeIndex(db,slot,{system:null,user:null},slot===0);
  if (file==="chat-index") new ChatIndex(db).documents(["test"]).next();
  if (file==="backup-copy") {
    db.exec("ATTACH DATABASE ':memory:' AS snapshot");
    for (const [table,columns] of tables) db.exec(`CREATE TABLE snapshot.${table} AS SELECT ${columns} FROM main.${table} LIMIT 0`);
  }
  return db;
}

function backupSource() {
  const db=new Database(":memory:");
  for (const [table,columns] of tables) db.exec(`CREATE TABLE ${table}(${columns})`);
  db.exec("CREATE TABLE meeting_projects(meeting TEXT, project TEXT) STRICT");
  return db;
}

function arities(checker:ts.TypeChecker, type:ts.TypeNode) {
  const length=checker.getTypeFromTypeNode(type).getProperty("length");
  if (!length) throw new Error("Expected a tuple of SQL parameters");
  const sizes=checker.getTypeOfSymbol(length);
  return (sizes.isUnion()?sizes.types:[sizes]).map(size=>{
    if (!size.isNumberLiteral()) throw new Error("SQL parameters must have a known length");
    return size.value;
  });
}

export function checkSql(files=Array.from(new Bun.Glob("src/storage/**/*.ts").scanSync())) {
  using main=database();
  const program=ts.createProgram(files,{target:ts.ScriptTarget.ESNext,module:ts.ModuleKind.Preserve,moduleResolution:ts.ModuleResolutionKind.Bundler,strict:true,types:["bun"]});
  const checker=program.getTypeChecker();
  let calls=0, variants=0;
  for (const file of files) {
    const source=program.getSourceFile(file)!;
    const name=file.split("/").pop()!.slice(0,-3);
    using local=name==="chat-index" || name==="backup-copy" ? database(name) : undefined;
    using backup=name==="backups" ? backupSource() : undefined;
    function inspect(node:ts.CallExpression, method:string) {
      const sql=node.arguments[0];
      const head=ts.isStringLiteralLike(sql) ? sql.text : ts.isTemplateExpression(sql) ? sql.head.text : "";
      const control=/^\s*(?:PRAGMA|BEGIN|COMMIT|ROLLBACK|CREATE|DROP|ATTACH|DETACH)\b/i;
      if (control.test(head)) {
        const text=ts.isTemplateExpression(sql) ? head+sql.templateSpans.map(span=>"?"+span.literal.text).join("") : head;
        if (/^\s*CREATE (?:TEMP )?TRIGGER\b/i.test(head) && /;\s*END\s*;?\s*$/i.test(text)) return;
        if (text.split(";").some(part=>part.trim() && !control.test(part))) throw new Error("Do not mix control SQL with data statements");
        return;
      }
      if (method==="exec" && name==="schema" && /^(library|chat|tasks|search)$/.test(sql.getText())) return;
      const receiver=ts.isPropertyAccessExpression(node.expression) ? node.expression.expression.getText() : "";
      const db=backup && (receiver==="source" || receiver==="snapshot.source") ? backup : local ?? main;
      const read=method==="query" || method==="prepare";
      const row=read && node.typeArguments?.[0];
      const params=node.typeArguments?.[read?1:0];
      if (read && (!row || !params)) throw new Error("Specify result and parameter types");
      if (!read && node.arguments.length!==(params?2:1)) throw new Error("Specify a parameter tuple and pass one array");
      const required=row ? checker.getTypeFromTypeNode(row).getProperties()
        .filter(p=>!(p.flags & ts.SymbolFlags.Optional)).map(p=>p.name) : [];
      const restore=name==="backups" && sql.getText()==="sql";
      const sizes=new Set(params && !restore ? arities(checker,params) : [0]);
      const found=new Set<number>();
      const queries=new Set<string>();
      for (const context of contexts(name)) {
        for (const text of expand(sql,checker,context)) {
          if (queries.has(text)) continue;
          queries.add(text);
          if (text.trim().replace(/;$/,"").includes(";")) throw new Error("Expected one SQL statement");
          using statement=db.prepare(text);
          const {paramsCount,columnNames}=statement;
          if (restore && paramsCount!==Number(context.arity)) throw new Error("Invalid restore field count");
          found.add(paramsCount);
          if (new Set(columnNames).size!==columnNames.length) throw new Error("Duplicate result columns");
          for (const key of required) {
            if (!columnNames.includes(key)) throw new Error("Missing result column "+key);
          }
        }
      }
      if (!queries.size || !restore && (sizes.size!==found.size || [...sizes].some(n=>!found.has(n)))) {
        throw new Error(`Expected ${[...sizes]} parameters, SQLite found ${[...found]}`);
      }
      calls++;
      variants+=queries.size;
    }
    function visit(node:ts.Node) {
      if (ts.isCallExpression(node)) {
        const declaration=checker.getResolvedSignature(node)?.declaration;
        const method=declaration && ts.isMethodDeclaration(declaration) && checker.getSymbolAtLocation(declaration.name);
        if (method && /^(query|prepare|run|exec)$/.test(method.name) &&
            checker.getFullyQualifiedName(method)===`"bun:sqlite".Database.${method.name}`) {
          try { inspect(node,method.name); }
          catch (error) {
            const {line}=source.getLineAndCharacterOfPosition(node.getStart());
            throw new Error(`${file}:${line+1} ${error}`);
          }
        }
      }
      ts.forEachChild(node,visit);
    }
    visit(source);
  }
  if (!calls) throw new Error("No SQL statements found");
  return {calls,variants};
}

if (import.meta.main) {
  const {calls,variants}=checkSql();
  console.log(`SQLite checked ${calls} statements (${variants} variants).`);
}
