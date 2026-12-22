import { lookup } from "node:dns/promises";

const PRIVATE = /^(10\.|127\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|::1$|f[cd])/;

/** Endpoint urls come from customers. Call this before each request to one. */
export async function assertPublicUrl(raw: string): Promise<URL> {
  const url = new URL(raw);
  if (url.protocol !== "https:") throw new Error(`not https: ${url.host}`);
  const { address } = await lookup(url.hostname);
  if (PRIVATE.test(address)) throw new Error(`private address: ${url.host}`);
  return url;
}
