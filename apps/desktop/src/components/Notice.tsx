interface Props {
  kind: "warn" | "danger";
  title: string;
  detail: string;
  action?: string;
}

export default function Notice({ kind, title, detail, action }: Props) {
  return (
    <div className="notice" data-kind={kind} role="status">
      <span className="t">{title}</span>
      <span className="d">{detail}</span>
      {action && <span className="a">{action}</span>}
    </div>
  );
}