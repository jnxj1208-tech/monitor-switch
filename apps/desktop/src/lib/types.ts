export type Source = "mac" | "win";
export type AddrSource = "local" | "cache" | "cloud" | "manual" | "none";

export interface AgentStatus {
  busy: boolean;
  action: string;
  progress: number;
  total: number;
  lastResult: string;
  displayOn: boolean;
  ok: boolean;
}

export interface AppState {
  host: string;
  port: number;
  addrSource: AddrSource;
  latencyMs: number;
  online: boolean;
  current: Source;
  status: AgentStatus;
}

export interface SyncInfo {
  ip: string;
  port: number;
  updatedAt: number;
  changed: boolean;
  pushed: boolean;
  error: string | null;
}

export interface Peer {
  name: string;
  port: string;
  source: Source;
}