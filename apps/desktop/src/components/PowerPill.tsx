interface Props {
  on: boolean;
  busy: boolean;
  onToggle: () => void;
}

export default function PowerPill({ on, busy, onToggle }: Props) {
  return (
    <button
      className="power"
      data-state={on ? "on" : "off"}
      disabled={busy}
      onClick={onToggle}
      aria-label={on ? "关闭显示器" : "打开显示器"}
    >
      <span className="glyph">
        <svg width="15" height="15" viewBox="0 0 16 16" fill="none" aria-hidden>
          <path d="M8 2.2v5.2" stroke="currentColor" strokeWidth="1.3" strokeLinecap="round" />
          <path
            d="M4.4 4.6a5 5 0 1 0 7.2 0"
            stroke="currentColor"
            strokeWidth="1.3"
            strokeLinecap="round"
          />
        </svg>
      </span>
      <span className="label">显示器</span>
      <span className="state">{busy ? "执行中…" : on ? "开" : "待机"}</span>
    </button>
  );
}