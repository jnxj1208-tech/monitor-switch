/** 动效令牌：与 packages/design-tokens/tokens.json 的 motion 段一致。
 *  组件内禁止硬编码时长/曲线，一律从这里取。 */
export const dur = {
  instant: 90,
  quick: 140,
  base: 200,
  slow: 280,
  deliberate: 420,
} as const;

export const ease = {
  standard: "cubic-bezier(.2,0,0,1)",
  enter: "cubic-bezier(.05,.7,.1,1)",
  exit: "cubic-bezier(.3,0,.8,.15)",
} as const;

export const reducedMotion = (): boolean =>
  typeof window !== "undefined" &&
  window.matchMedia("(prefers-reduced-motion: reduce)").matches;

/** 供 JS 编排使用的等待（不用于 CSS 过渡） */
export const wait = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));