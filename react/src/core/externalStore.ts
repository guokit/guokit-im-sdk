/**
 * 外部状态的最小契约，React 侧交给 `useSyncExternalStore`。
 *
 * - `subscribe` 与 `getSnapshot` 会被**不带 this** 地传出去，实现必须是闭包或箭头函数属性；
 * - `getSnapshot` 在没变化时必须返回同一引用，否则会无限重渲染。
 */
export interface ExternalStore<T> {
  subscribe(fn: () => void): () => void
  getSnapshot(): T
}

/**
 * 监听器集合：第一个订阅者进来时调 `onFirst`，最后一个离开时调 `onLast`（用来挂上、摘掉 SDK 事件）。
 * 同一个函数订阅两次算两个订阅者；取消函数可重复调用。
 */
export class ListenerSet {
  private entries = new Set<{ fn: () => void }>()

  constructor(
    private onFirst?: () => void,
    private onLast?: () => void,
  ) {}

  get size(): number {
    return this.entries.size
  }

  add(fn: () => void): () => void {
    if (this.entries.size === 0) this.onFirst?.()
    const entry = { fn }
    this.entries.add(entry)
    return () => {
      if (!this.entries.delete(entry)) return
      if (this.entries.size === 0) this.onLast?.()
    }
  }

  notify(): void {
    for (const e of [...this.entries]) e.fn()
  }

  /** 丢掉全部订阅者，不调 onLast（销毁时用，调用方自己收尾）。 */
  clear(): void {
    this.entries.clear()
  }
}
