import type { ReactNode } from 'react'
import type { ImRoute } from './navigator'

/**
 * 路由 → 页面。各片实现页面后在这里登记；没登记的路由渲染空（开发期提示）。
 * 单独成文件，避免 navigator 与页面互相 import。
 */
type Renderer = (route: ImRoute) => ReactNode
const registry: Partial<Record<ImRoute['name'], Renderer>> = {}

export function registerRoute<N extends ImRoute['name']>(name: N, render: (route: Extract<ImRoute, { name: N }>) => ReactNode) {
  registry[name] = render as Renderer
}

export function renderRoute(route: ImRoute): ReactNode {
  return registry[route.name]?.(route) ?? null
}
