import { invoke } from "@tauri-apps/api/core";
import type { AppState, Source, SyncInfo } from "./types";

const isTauri = typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;

/* ── 浏览器预览用的假后端（仅 dev，不带进生产行为） ───────── */
let mockBusy = false;
let mockProgress = 0;
let mockCurrent: Source = "mac";
let mockTimer: number | undefined;

const mockState = (): AppState => ({
  host: "192.168.0.199",
  port: 8000,
  addrSource: "cache",
  latencyMs: 18,
  online: true,
  current: mockCurrent,
  status: {
    busy: mockBusy,
    action: mockBusy ? "switch_win" : "idle",
    progress: mockBusy ? mockProgress : 1,
    total: mockBusy ? 17 : 1,
    lastResult: "",
    displayOn: true,
    ok: true,
  },
});

const runMock = (target: Source) => {
  if (mockBusy) return;
  mockBusy = true;
  mockProgress = 0;
  window.clearInterval(mockTimer);
  mockTimer = window.setInterval(() => {
    mockProgress += 1;
    if (mockProgress >= 17) {
      window.clearInterval(mockTimer);
      mockBusy = false;
      mockCurrent = target;
    }
  }, 320);
};

export const api = {
  async bootstrap(): Promise<AppState> {
    if (!isTauri) return mockState();
    return invoke<AppState>("bootstrap");
  },

  async refresh(): Promise<AppState> {
    if (!isTauri) return mockState();
    return invoke<AppState>("refresh");
  },

  async switchSource(target: Source): Promise<void> {
    if (!isTauri) {
      runMock(target);
      return;
    }
    return invoke<void>("switch_source", { action: target });
  },

  async power(on: boolean): Promise<void> {
    if (!isTauri) return;
    return invoke<void>("power", { on });
  },

  async syncNow(): Promise<SyncInfo> {
    if (!isTauri) {
      return { ip: "192.168.0.199", port: 8000, updatedAt: Date.now(), changed: false, pushed: false, error: null };
    }
    return invoke<SyncInfo>("sync_now");
  },

  async discover(): Promise<string | null> {
    if (!isTauri) return "192.168.0.199";
    return invoke<string | null>("discover");
  },

  async setHost(host: string, port: number): Promise<void> {
    if (!isTauri) return;
    return invoke<void>("set_host", { host, port });
  },

  async hide(): Promise<void> {
    if (!isTauri) return;
    return invoke<void>("hide_window");
  },

  async quit(): Promise<void> {
    if (!isTauri) return;
    return invoke<void>("quit_app");
  },

  /** 平台标记，用于标题栏样式（mac 红绿灯 / win 自定义按钮） */
  platform(): "mac" | "win" {
    if (typeof navigator === "undefined") return "mac";
    return /Mac|iPhone|iPad/.test(navigator.platform) ? "mac" : "win";
  },
};