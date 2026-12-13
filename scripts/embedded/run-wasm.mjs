// Runs the wasm32 build of the Embedded Swift smoke program (scripts/check-embedded.sh) in node.
// Usage: node run-wasm.mjs smoke.wasm
// Prints what the program wrote with putchar. Exits with the program's status, or 133 if the WebAssembly code
// trapped (the same status a trap gives a native program on arm64, so the script checks both the same way).
import { readFileSync } from 'node:fs';

let out = '';
const { instance } = await WebAssembly.instantiate(readFileSync(process.argv[2]), {
  env: { putchar: (c) => { out += String.fromCharCode(c); return c; } },
});
let status = 0;
try {
  status = instance.exports.__main_argc_argv(0, 0);
} catch (e) {
  process.stdout.write(out);
  console.log('TRAP: ' + e.message);
  process.exit(133);
}
process.stdout.write(out);
process.exit(status);
