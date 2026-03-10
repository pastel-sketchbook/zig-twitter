import type { AppState } from '../state'
import { createActionHandlers } from './action-handlers'
import { createFeedHandlers } from './feed-handlers'
import { createUserHandlers } from './user-handlers'

export function createHandlers(state: AppState) {
  return {
    ...createFeedHandlers(state),
    ...createActionHandlers(state),
    ...createUserHandlers(state),
  }
}

export type Handlers = ReturnType<typeof createHandlers>
