import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { timingSafeEqual } from "node:crypto";
import type { Address, Hex } from "viem";
import type { RelayRequest, RelayerConfig } from "./relayer.js";
import { BadRequest, parseRelayRequest } from "./schema.js";
import { NO_SPONSOR, type Receipt } from "./types.js";

/** The slice of Relayer the server uses (the real Relayer satisfies it; tests pass a stub). */
export interface RelayerLike {
  readonly address: Address;
  readonly cfg: RelayerConfig;
  readonly chainId: number;
  validate(req: RelayRequest, nowSec: bigint): Promise<{ fee: bigint; gas: bigint }>;
  simulate(req: RelayRequest, fee: bigint): Promise<void>;
  submit(req: RelayRequest, fee: bigint): Promise<Hex>;
  receipt(w: RelayRequest["withdrawal"], nowSec: bigint): Promise<{ receipt: Receipt; signature: Hex }>;
  digest(w: RelayRequest["withdrawal"]): Hex;
  /** Current fee caps from the node, in wei. */
  maxFeePerGas(): Promise<bigint>;
  balance(): Promise<bigint>;
}

export type ServerConfig = {
  dryRun: boolean;
  /** Reject when the simulated gas is above this. */
  maxGas: bigint;
  /** Reject (503) while the network max fee per gas is above this, wei. */
  maxFeePerGasCap: bigint;
  /** Reject when the relayer fee exceeds this share of the amount, bps (sanity cap on top of the signed maxFee). */
  maxFeeBps: bigint;
  maxBodyBytes: number;
  rateLimit: { max: number; windowMs: number };
  /** If set, POST /relay needs `Authorization: Bearer <key>`. */
  apiKey?: string;
  /** If set, only these tokens are relayed (lowercased addresses). */
  tokenAllowlist?: Set<string>;
  /** Trust X-Forwarded-For (only behind your own reverse proxy / tunnel). */
  trustProxy: boolean;
  corsOrigin?: string;
};

export const DEFAULTS: Omit<ServerConfig, "dryRun"> = {
  maxGas: 1_500_000n,
  maxFeePerGasCap: 50_000_000_000n,
  maxFeeBps: 500n,
  maxBodyBytes: 16 * 1024,
  rateLimit: { max: 20, windowMs: 60_000 },
  trustProxy: false,
};

export type Counters = { accepted: number; submitted: number; failed: number; rejected: number; rateLimited: number; dryRun: number };

export class RelayServer {
  readonly counters: Counters = { accepted: 0, submitted: 0, failed: 0, rejected: 0, rateLimited: 0, dryRun: 0 };
  readonly startedAt = Date.now();
  private hits = new Map<string, number[]>();
  private seen = new Map<string, number>(); // withdrawal digest -> unix ms, dedupe
  private chain: Promise<any> = Promise.resolve(); // serialises live sends (one nonce at a time)
  private server?: Server;

  constructor(
    readonly relayer: RelayerLike,
    readonly cfg: ServerConfig,
    readonly now: () => number = Date.now,
  ) {}

  listen(port: number, host = "127.0.0.1"): Promise<Server> {
    this.server = createServer((req, res) => void this.handle(req, res));
    this.server.requestTimeout = 15_000;
    this.server.headersTimeout = 10_000;
    this.server.keepAliveTimeout = 5_000;
    return new Promise((ok, fail) => {
      this.server!.once("error", fail);
      this.server!.listen(port, host, () => ok(this.server!));
    });
  }

  async close(): Promise<void> {
    await new Promise<void>((r) => (this.server ? this.server.close(() => r()) : r()));
    await this.chain.catch(() => undefined);
  }

  private json(res: ServerResponse, code: number, body: unknown) {
    const s = JSON.stringify(body, (_k, v) => (typeof v === "bigint" ? v.toString() : v));
    res.writeHead(code, {
      "content-type": "application/json",
      "content-length": Buffer.byteLength(s),
      "cache-control": "no-store",
      "x-content-type-options": "nosniff",
      ...(this.cfg.corsOrigin ? { "access-control-allow-origin": this.cfg.corsOrigin, vary: "origin" } : {}),
    });
    res.end(s);
  }

  private ip(req: IncomingMessage): string {
    if (this.cfg.trustProxy) {
      const xff = req.headers["x-forwarded-for"];
      const first = (Array.isArray(xff) ? xff[0] : xff)?.split(",")[0]?.trim();
      if (first) return first;
    }
    return req.socket.remoteAddress ?? "unknown";
  }

  private limited(ip: string): boolean {
    const t = this.now();
    const { max, windowMs } = this.cfg.rateLimit;
    const arr = (this.hits.get(ip) ?? []).filter((x) => t - x < windowMs);
    if (arr.length >= max) {
      this.hits.set(ip, arr);
      return true;
    }
    arr.push(t);
    this.hits.set(ip, arr);
    if (this.hits.size > 10_000) for (const [k, v] of this.hits) if (!v.some((x) => t - x < windowMs)) this.hits.delete(k);
    return false;
  }

  private authorized(req: IncomingMessage): boolean {
    if (!this.cfg.apiKey) return true;
    const h = req.headers.authorization ?? "";
    const got = Buffer.from(h.startsWith("Bearer ") ? h.slice(7) : "");
    const want = Buffer.from(this.cfg.apiKey);
    return got.length === want.length && timingSafeEqual(got, want);
  }

  private readBody(req: IncomingMessage): Promise<unknown> {
    return new Promise((ok, fail) => {
      const len = Number(req.headers["content-length"] ?? 0);
      if (len > this.cfg.maxBodyBytes) return fail(Object.assign(new Error("body too large"), { code: 413 }));
      const chunks: Buffer[] = [];
      let size = 0;
      req.on("data", (c: Buffer) => {
        size += c.length;
        if (size > this.cfg.maxBodyBytes) {
          fail(Object.assign(new Error("body too large"), { code: 413 }));
          req.destroy();
          return;
        }
        chunks.push(c);
      });
      req.on("end", () => {
        try {
          ok(JSON.parse(Buffer.concat(chunks).toString("utf8")));
        } catch {
          fail(new BadRequest("invalid JSON"));
        }
      });
      req.on("error", fail);
    });
  }

  async handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
    try {
      const url = new URL(req.url ?? "/", "http://x");
      if (req.method === "OPTIONS" && this.cfg.corsOrigin) {
        res.writeHead(204, {
          "access-control-allow-origin": this.cfg.corsOrigin,
          "access-control-allow-methods": "GET, POST, OPTIONS",
          "access-control-allow-headers": "content-type, authorization",
          "access-control-max-age": "600",
        });
        return void res.end();
      }
      if (req.method === "GET" && url.pathname === "/health") {
        return this.json(res, 200, {
          ok: true,
          chainId: this.relayer.chainId,
          relayer: this.relayer.address,
          contracts: { forwarder: this.relayer.cfg.forwarder, registry: this.relayer.cfg.registry, tank: this.relayer.cfg.tank },
          uptimeSec: Math.floor((this.now() - this.startedAt) / 1000),
        });
      }
      if (req.method === "GET" && url.pathname === "/status") {
        let balanceWei: string | null = null;
        try {
          balanceWei = (await this.relayer.balance()).toString();
        } catch {
          /* RPC down: still report the rest */
        }
        return this.json(res, 200, {
          ok: true,
          dryRun: this.cfg.dryRun,
          chainId: this.relayer.chainId,
          relayer: this.relayer.address,
          balanceWei,
          config: {
            minFeeBps: this.relayer.cfg.minFeeBps,
            maxFeeBps: this.cfg.maxFeeBps,
            maxGas: this.cfg.maxGas,
            maxFeePerGasCap: this.cfg.maxFeePerGasCap,
            maxBodyBytes: this.cfg.maxBodyBytes,
            rateLimit: this.cfg.rateLimit,
            receiptWindowSec: this.relayer.cfg.receiptWindow,
            authRequired: !!this.cfg.apiKey,
            tokenAllowlist: this.cfg.tokenAllowlist ? [...this.cfg.tokenAllowlist] : null,
          },
          counters: this.counters,
          uptimeSec: Math.floor((this.now() - this.startedAt) / 1000),
        });
      }
      if (url.pathname === "/relay") {
        if (req.method !== "POST") return this.json(res, 405, { ok: false, error: "use POST" });
        return await this.relay(req, res);
      }
      return this.json(res, 404, { ok: false, error: "not found" });
    } catch (e) {
      this.json(res, 500, { ok: false, error: "internal error" });
      console.error("[relay-server]", (e as Error).message);
    }
  }

  private async relay(req: IncomingMessage, res: ServerResponse) {
    if (this.limited(this.ip(req))) {
      this.counters.rateLimited++;
      res.setHeader("retry-after", String(Math.ceil(this.cfg.rateLimit.windowMs / 1000)));
      return this.json(res, 429, { ok: false, error: "rate limited" });
    }
    if (!this.authorized(req)) return this.json(res, 401, { ok: false, error: "unauthorized" });
    if (!String(req.headers["content-type"] ?? "").toLowerCase().startsWith("application/json")) {
      return this.json(res, 415, { ok: false, error: "content-type must be application/json" });
    }
    let rr: RelayRequest;
    try {
      rr = parseRelayRequest(await this.readBody(req));
    } catch (e) {
      this.counters.rejected++;
      const code = (e as { code?: number }).code === 413 ? 413 : 400;
      return this.json(res, code, { ok: false, error: (e as Error).message });
    }
    const w = rr.withdrawal;
    const reject = (code: number, error: string) => {
      this.counters.rejected++;
      return this.json(res, code, { ok: false, error });
    };

    // Policy checks that need no RPC.
    const nowSec = BigInt(Math.floor(this.now() / 1000));
    if (nowSec > w.deadline) return reject(422, "expired");
    if (nowSec < w.notBefore) return reject(425, "notBefore not reached");
    const me = this.relayer.address.toLowerCase();
    if (w.exclusiveRelayer.toLowerCase() !== "0x0000000000000000000000000000000000000000" && w.exclusiveRelayer.toLowerCase() !== me && nowSec < w.exclusiveUntil) {
      return reject(422, "exclusive to another relayer");
    }
    if (this.cfg.tokenAllowlist && !this.cfg.tokenAllowlist.has(w.token.toLowerCase())) return reject(422, "token not allowed");
    if (w.maxFee * 10_000n > w.amount * this.cfg.maxFeeBps) return reject(422, `maxFee above ${this.cfg.maxFeeBps} bps of amount`);
    const digest = this.relayer.digest(w);
    const prev = this.seen.get(digest);
    if (prev !== undefined && this.now() - prev < 10 * 60_000) return reject(409, "duplicate request");

    // Validation + simulation (estimateGas and eth_call). Nothing is broadcast here.
    let fee: bigint, gas: bigint;
    try {
      if ((await this.relayer.maxFeePerGas()) > this.cfg.maxFeePerGasCap) {
        this.counters.rejected++;
        res.setHeader("retry-after", "30");
        return this.json(res, 503, { ok: false, error: "network gas price above relayer cap, retry later" });
      }
      ({ fee, gas } = await this.relayer.validate(rr, nowSec));
      if (gas > this.cfg.maxGas) return reject(422, `gas ${gas} above cap ${this.cfg.maxGas}`);
      const sponsored = !!rr.sponsor && rr.sponsor.integrator !== NO_SPONSOR.integrator;
      if (!sponsored && fee > w.maxFee) return reject(422, "fee above signed maxFee");
      if (fee * 10_000n > w.amount * this.cfg.maxFeeBps) return reject(422, "fee above relayer cap");
      await this.relayer.simulate(rr, fee);
    } catch (e) {
      return reject(422, `rejected: ${shortErr(e)}`);
    }
    this.counters.accepted++;
    this.seen.set(digest, this.now());
    if (this.seen.size > 5_000) for (const [k, t] of this.seen) if (this.now() - t > 10 * 60_000) this.seen.delete(k);

    if (this.cfg.dryRun) {
      this.counters.dryRun++;
      return this.json(res, 200, { ok: true, dryRun: true, fee, gas, withdrawal: digest });
    }

    // Live: sign a receipt, then send one transaction at a time.
    try {
      const result: { receipt: Receipt; signature: Hex; txHash: Hex } = await (this.chain = this.chain.catch(() => undefined).then(async () => {
        const { receipt, signature } = await this.relayer.receipt(w, nowSec);
        const txHash = await this.relayer.submit(rr, fee);
        return { receipt, signature, txHash };
      }));
      this.counters.submitted++;
      return this.json(res, 200, { ok: true, dryRun: false, fee, gas, withdrawal: digest, txHash: result.txHash, receipt: result.receipt, receiptSignature: result.signature });
    } catch (e) {
      this.counters.failed++;
      this.seen.delete(digest);
      return this.json(res, 502, { ok: false, error: `submit failed: ${shortErr(e)}` });
    }
  }
}

function shortErr(e: unknown): string {
  const x = e as { shortMessage?: string; message?: string };
  return (x.shortMessage ?? x.message ?? "error").split("\n")[0]!.slice(0, 300);
}

/** Adapts the real Relayer to RelayerLike. */
export function fromRelayer(r: import("./relayer.js").Relayer): RelayerLike {
  return {
    address: r.address,
    cfg: r.cfg,
    chainId: r.wallet.chain.id,
    validate: (q, n) => r.validate(q, n),
    simulate: (q, f) => r.simulate(q, f),
    submit: (q, f) => r.submit(q, f),
    receipt: (w, n) => r.receipt(w, n),
    digest: (w) => r.digest(w),
    maxFeePerGas: async () => (await r.pub.estimateFeesPerGas()).maxFeePerGas,
    balance: () => r.pub.getBalance({ address: r.address }),
  };
}
