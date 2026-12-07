import { CS_PREFIX, rawurlencode } from './client.js'
import { GroupMethods } from './groups.js'
import {
  agentBody, list, num, obj, settingsBody, str, toServiceAgent, toServiceSession, toServiceSettings,
  type AgentRef, type ImportServiceInput, type ImportServicesResult, type Json, type ReplaceAgentsResult, type ServiceAgent,
  type ServiceAgentInput, type ServicePage, type ServiceRef, type ServiceSession, type ServiceSettings, type ServiceStatus,
  type ServiceSummary, type Token,
} from './models.js'

const servicePath = (serviceId: string) => '/services/' + rawurlencode(serviceId)
const agentPath = (serviceId: string, externalId: string) => servicePath(serviceId) + '/agents/' + rawurlencode(externalId)

/** 内部：客服主体与坐席，走 `/api/imcs/v1/server`。需服务端 ≥ v1.20.0（对账、整份替换、批量导入 ≥ v1.21.0）。 */
export class ServiceMethods extends GroupMethods {
  /**
   * 建或改一个客服主体，返回 `serviceId` 与 `userId`（用户给它发消息用的 `@cs:<主体标识>`）。
   * `settings` 不给是不改已有设置，给了整个替换（没给的项用站点设置）。
   */
  async upsertService(serviceId: string, name: string, options: { avatarUrl?: string; settings?: ServiceSettings } = {}): Promise<ServiceRef> {
    const body: Json = { name, avatar_url: options.avatarUrl ?? '' }
    if (options.settings !== undefined) body.settings = settingsBody(options.settings)
    const d = await this.call('PUT', servicePath(serviceId), { body, prefix: CS_PREFIX })
    return { serviceId: str(d.service_id), userId: str(d.user_id) }
  }

  /** 1 启用，0 停用（用户发不进来，未结束的接待结束，坐席断开）。 */
  async setServiceStatus(serviceId: string, status: number): Promise<ServiceStatus> {
    const d = await this.call('PATCH', servicePath(serviceId), { body: { status }, prefix: CS_PREFIX })
    return { serviceId: str(d.service_id), status: num(d.status) }
  }

  /** 主体资料、坐席数、在线坐席数与排队数。 */
  async serviceSummary(serviceId: string): Promise<ServiceSummary> {
    const d = await this.call('GET', servicePath(serviceId) + '/summary', { prefix: CS_PREFIX })
    return {
      serviceId: str(d.service_id), userId: str(d.user_id), name: str(d.name), avatarUrl: str(d.avatar_url),
      status: num(d.status), blocked: num(d.blocked), settings: toServiceSettings(obj(d.settings)),
      agents: num(d.agents), agentsOnline: num(d.agents_online), queueCount: num(d.queue_count),
    }
  }

  /** 主体列表，对账用（`limit` 默认 50）；`nextCursor` 为空串即没有了。 */
  async services(options: { cursor?: string; limit?: number } = {}): Promise<ServicePage> {
    const d = await this.call('GET', '/services', {
      query: { cursor: options.cursor || undefined, limit: options.limit ?? 50 }, prefix: CS_PREFIX,
    })
    return {
      items: list(d.items, o => ({
        serviceId: str(o.service_id), name: str(o.name), status: num(o.status), blocked: num(o.blocked), updatedAt: str(o.updated_at),
      })),
      nextCursor: str(d.next_cursor),
    }
  }

  /** 主体在职的全部坐席。 */
  async serviceAgents(serviceId: string): Promise<ServiceAgent[]> {
    const d = await this.call('GET', servicePath(serviceId) + '/agents', { prefix: CS_PREFIX })
    return list(d.items, toServiceAgent)
  }

  /** 坐席整份替换：多的移除，少的补上，没变的不动；空数组是全部移除。最多 500 个，`externalId` 不区分大小写、不能重复。 */
  async replaceServiceAgents(serviceId: string, agents: ServiceAgentInput[]): Promise<ReplaceAgentsResult> {
    const d = await this.call('PUT', servicePath(serviceId) + '/agents', { body: { agents: agents.map(agentBody) }, prefix: CS_PREFIX })
    return { added: num(d.added), updated: num(d.updated), removed: num(d.removed) }
  }

  /** 主体未结束的接待（排队中与接待中），最多 200 条。 */
  async serviceSessions(serviceId: string): Promise<ServiceSession[]> {
    const d = await this.call('GET', servicePath(serviceId) + '/sessions', { prefix: CS_PREFIX })
    return list(d.items, toServiceSession)
  }

  /** 批量导入主体与坐席，首次接入用：最多 100 个主体、合计 500 个坐席。遇错即停，可整批重试。 */
  async importServices(services: ImportServiceInput[]): Promise<ImportServicesResult> {
    const body = services.map(s => {
      const o: Json = { service_id: s.serviceId, name: s.name }
      if (s.avatarUrl !== undefined) o.avatar_url = s.avatarUrl
      if (s.settings !== undefined) o.settings = settingsBody(s.settings)
      if (s.agents !== undefined) o.agents = s.agents.map(agentBody)
      return o
    })
    const d = await this.call('POST', '/services/batch', { body: { services: body }, prefix: CS_PREFIX })
    return { services: num(d.services), agents: num(d.agents) }
  }

  /** 建或改一名坐席（你方员工）；移除过的重新启用。`maxConcurrent` 不给：新建缺省 5，已有的不改。 */
  async upsertServiceAgent(serviceId: string, externalId: string, nickname: string, options: { maxConcurrent?: number } = {}): Promise<AgentRef> {
    const body: Json = { nickname }
    if (options.maxConcurrent !== undefined) body.max_concurrent = options.maxConcurrent
    const d = await this.call('PUT', agentPath(serviceId, externalId), { body, prefix: CS_PREFIX })
    return { serviceId: str(d.service_id), externalId: str(d.external_id), agentId: num(d.agent_id) }
  }

  /** 移除坐席：令牌失效、断开，接待中的转回排队。本来就不在的也算成功。返回的 `agentId` 为 0。 */
  async removeServiceAgent(serviceId: string, externalId: string): Promise<AgentRef> {
    const d = await this.call('DELETE', agentPath(serviceId, externalId), { prefix: CS_PREFIX })
    return { serviceId: str(d.service_id), externalId: str(d.external_id), agentId: num(d.agent_id) }
  }

  /** 签坐席令牌（2 小时，工作台页面自动续期）。**签之前请自己确认该员工有权限。** */
  async issueAgentToken(serviceId: string, externalId: string): Promise<Token> {
    const d = await this.call('POST', agentPath(serviceId, externalId) + '/token', { prefix: CS_PREFIX })
    return { token: str(d.token), expiresAt: str(d.expires_at) }
  }
}
