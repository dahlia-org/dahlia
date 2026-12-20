// Electrobun ships its SDK as TypeScript source. Check our files against its types.
import ts from "typescript";

const config = ts.getParsedCommandLineOfConfigFile("tsconfig.json", {}, {
  ...ts.sys, onUnRecoverableConfigFileDiagnostic: diagnostic => { throw diagnostic; },
})!;
const program = ts.createProgram(config.fileNames, config.options);
const diagnostics = [...config.errors, ...program.getOptionsDiagnostics(), ...program.getGlobalDiagnostics()];
for (const file of program.getSourceFiles()) {
  if (program.isSourceFileFromExternalLibrary(file)) continue;
  diagnostics.push(...program.getSyntacticDiagnostics(file), ...program.getSemanticDiagnostics(file));
}
if (diagnostics.length) {
  console.error(ts.formatDiagnostics(diagnostics, { ...ts.sys, getNewLine: () => "\n", getCanonicalFileName: name => name }));
  process.exit(1);
}
