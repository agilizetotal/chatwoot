/* global axios */
import ApiClient from './ApiClient';

// Account-wide Kanban board settings (agilizetotal fork).
class KanbanSettingsAPI extends ApiClient {
  constructor() {
    super('kanban_settings', { accountScoped: true });
  }

  show() {
    return axios.get(this.url);
  }

  update(settings) {
    return axios.patch(this.url, settings);
  }
}

export default new KanbanSettingsAPI();
