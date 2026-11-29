/* global axios */
import ApiClient from './ApiClient';

// WhatsApp inboxes through the Evolution API (agilizetotal fork).
class EvolutionInboxesAPI extends ApiClient {
  constructor() {
    super('evolution_inboxes', { accountScoped: true });
  }

  status() {
    return axios.get(this.url);
  }

  createInbox(name) {
    return axios.post(this.url, { name });
  }

  connectionState(inboxId) {
    return axios.get(`${this.url}/${inboxId}`);
  }

  qr(inboxId, number) {
    return axios.post(`${this.url}/${inboxId}/qr`, number ? { number } : {});
  }
}

export default new EvolutionInboxesAPI();
