import type { Source } from "../lib/types";

interface Props {
  current: Source;
  busy: boolean;
  onPick: (s: Source) => void;
}

const PEERS: { source: Source; name: string; port: string }[] = [
  { source: "mac", name: "Mac", port: "HDMI 1" },
  { source: "win", name: "Windows", port: "DisplayPort" },
];

export default function SourceRoute({ current, busy, onPick }: Props) {
  return (
    <section className="route" role="group" aria-label="输入源">
      {PEERS.map((p, i) => (
        <Fragmentish key={p.source} peer={p} active={current === p.source} busy={busy} onPick={onPick} index={i} />
      ))}
    </section>
  );
}

function Fragmentish({
  peer,
  active,
  busy,
  onPick,
  index,
}: {
  peer: { source: Source; name: string; port: string };
  active: boolean;
  busy: boolean;
  onPick: (s: Source) => void;
  index: number;
}) {
  const card = (
    <button
      className={`card${active ? " active" : ""}`}
      aria-pressed={active}
      aria-label={`切到 ${peer.name}${active ? "，当前输入源" : ""}`}
      disabled={busy}
      onClick={() => onPick(peer.source)}
    >
      <span className="tag">当前</span>
      <span className="name">{peer.name}</span>
      <span className="port">{peer.port}</span>
    </button>
  );

  return index === 0 ? (
    <>
      {card}
      <div className="link" aria-hidden />
    </>
  ) : (
    card
  );
}