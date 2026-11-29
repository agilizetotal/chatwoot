/* global axios */
import ApiClient from './ApiClient';

// Follow-up agenda of the Kanban board (agilizetotal fork).
class KanbanFollowUpsAPI extends ApiClient {
  constructor() {
    super('kanban_follow_ups', { accountScoped: true });
  }

  list(params = {}) {
    return axios.get(this.url, { params });
  }
}

export default new KanbanFollowUpsAPI();
