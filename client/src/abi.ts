import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import type { Abi, Hex } from "viem";

const OUT = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "out");

/** Loads ABI and creation bytecode from the Foundry build output (run `forge build` first). */
export function artifact(file: string, name = file.replace(/\.sol$/, "")): { abi: Abi; bytecode: Hex } {
  const j = JSON.parse(readFileSync(join(OUT, file, `${name}.json`), "utf8"));
  return { abi: j.abi as Abi, bytecode: j.bytecode.object as Hex };
}
