interface Props {
  progress: number;
  total: number;
  busy: boolean;
}

export default function SequenceMeter({ progress, total, busy }: Props) {
  // 空闲时始终显示完整 17 步刻度尺（那是真实存在的序列长度）
  const count = busy ? Math.max(total, 1) : 17;
  const ticks = Array.from({ length: count }, (_, i) => {
    const n = i + 1;
    const cls = !busy
      ? "tick"
      : n < progress
        ? "tick done"
        : n === progress
          ? "tick current"
          : "tick";
    return <span key={n} className={cls} />;
  });

  return (
    <div className="meter-slot">
      <div
        className="meter"
        role="progressbar"
        aria-label="输入源切换序列"
        aria-valuemin={0}
        aria-valuemax={count}
        aria-valuenow={busy ? progress : 0}
      >
        {ticks}
      </div>
      <div className="meter-label">
        {busy ? `正在切换 · ${progress} / ${count}` : `就绪 · ${count} 步序列`}
      </div>
    </div>
  );
}