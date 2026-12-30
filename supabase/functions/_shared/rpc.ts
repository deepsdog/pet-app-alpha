// Calls a database function over the Data API.
export type Rpc = (name: string, params: Record<string, unknown>) => Promise<unknown>;

export const rpcClient = (url: string, apikey: string, authorization: string): Rpc => async (name, params) => {
  const res = await fetch(`${url}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey, authorization, "content-type": "application/json" },
    body: JSON.stringify(params),
    signal: AbortSignal.timeout(10000),
  });
  const text = await res.text();
  const data = text ? JSON.parse(text) : null;
  if (!res.ok) throw new Error(data?.message ?? `HTTP ${res.status}`);
  return data;
};
