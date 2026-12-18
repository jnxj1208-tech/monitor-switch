import { api } from "../lib/api";

export default function TitleBar({ platform }: { platform: "mac" | "win" }) {
  return (
    <div className="titlebar" data-tauri-drag-region>
      <span className="mark" data-tauri-drag-region aria-hidden>
        <svg width="15" height="15" viewBox="0 0 16 16" fill="none">
          <rect x="1.6" y="2.8" width="12.8" height="8.4" rx="1.8" stroke="currentColor" strokeWidth="1.1" />
          <path d="M5.4 13.4h5.2" stroke="currentColor" strokeWidth="1.1" strokeLinecap="round" />
          <path d="M1 7h12.6" stroke="currentColor" strokeWidth="1.1" opacity=".45" />
          <circle cx="14.2" cy="7" r="1.15" fill="var(--mac)" />
        </svg>
      </span>

      <div className="win-actions">
        {platform === "win" && (
          <button title="收起到托盘" aria-label="收起到托盘" onClick={() => void api.hide()}>
            <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden>
              <path d="M2 5h6" stroke="currentColor" strokeWidth="1.2" strokeLinecap="round" />
            </svg>
          </button>
        )}
        <button title="收起面板" aria-label="收起面板" onClick={() => void api.hide()}>
          <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden>
            <path
              d="M2.4 2.4l5.2 5.2M7.6 2.4l-5.2 5.2"
              stroke="currentColor"
              strokeWidth="1.2"
              strokeLinecap="round"
            />
          </svg>
        </button>
      </div>
    </div>
  );
}