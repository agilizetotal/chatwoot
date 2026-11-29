<script setup>
// WhatsApp inbox through the Evolution API (agilizetotal fork). The admin only
// types a name: the server creates the Evolution instance and its Chatwoot
// integration, then this page shows the QR code (or a pairing code) until the
// phone connects, and moves on to the usual "add agents" step.
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRouter } from 'vue-router';
import { useStore } from 'dashboard/composables/store';
import { useAlert } from 'dashboard/composables';
import EvolutionInboxesApi from 'dashboard/api/evolutionInboxes';

import PageHeader from '../../SettingsSubPageHeader.vue';
import NextButton from 'dashboard/components-next/button/Button.vue';
import Spinner from 'shared/components/Spinner.vue';

const STATE_POLL_MS = 3000;
const QR_REFRESH_MS = 35000;
// Evolution caps how many QR codes one connection attempt may generate; past
// this the page waits for the admin instead of burning attempts.
const MAX_AUTO_QR = 6;

const { t } = useI18n();
const router = useRouter();
const store = useStore();

const configured = ref(null);
const name = ref('');
const nameError = ref(false);
const creating = ref(false);
const inboxId = ref(null);

const qrcode = ref('');
const qrLoading = ref(false);
const qrError = ref(false);
const qrPaused = ref(false);
const autoQrCount = ref(0);
const state = ref('');

const usePhone = ref(false);
const phone = ref('');
const pairingCode = ref('');
const pairingLoading = ref(false);

let stateTimer = null;
let qrTimer = null;

const isConnected = computed(() => state.value === 'open');
const formattedPairingCode = computed(() =>
  pairingCode.value.length === 8
    ? `${pairingCode.value.slice(0, 4)}-${pairingCode.value.slice(4)}`
    : pairingCode.value
);

const stopTimers = () => {
  clearInterval(stateTimer);
  clearTimeout(qrTimer);
  stateTimer = null;
  qrTimer = null;
};

const goToAgents = () => {
  stopTimers();
  router.replace({
    name: 'settings_inboxes_add_agents',
    params: { page: 'new', inbox_id: inboxId.value },
  });
};

const onConnected = async () => {
  state.value = 'open';
  stopTimers();
  await store.dispatch('inboxes/get');
  setTimeout(goToAgents, 1200);
};

const fetchQr = async () => {
  if (!inboxId.value || isConnected.value) return;
  qrLoading.value = true;
  qrError.value = false;
  try {
    const { data } = await EvolutionInboxesApi.qr(inboxId.value);
    if (data.state === 'open') {
      onConnected();
      return;
    }
    qrcode.value = data.qrcode || '';
    if (!qrcode.value) qrError.value = true;
  } catch (error) {
    qrError.value = true;
  } finally {
    qrLoading.value = false;
  }
};

// Keeps a fresh QR on screen for a while, then pauses until asked again.
const scheduleQr = () => {
  clearTimeout(qrTimer);
  if (isConnected.value || usePhone.value) return;
  if (autoQrCount.value >= MAX_AUTO_QR) {
    qrPaused.value = true;
    qrcode.value = '';
    return;
  }
  autoQrCount.value += 1;
  fetchQr();
  qrTimer = setTimeout(scheduleQr, QR_REFRESH_MS);
};

const restartQr = () => {
  qrPaused.value = false;
  autoQrCount.value = 0;
  usePhone.value = false;
  pairingCode.value = '';
  scheduleQr();
};

const pollState = async () => {
  try {
    const { data } = await EvolutionInboxesApi.connectionState(inboxId.value);
    state.value = data.state || '';
    if (data.state === 'open') onConnected();
  } catch {
    // A failed poll just waits for the next one.
  }
};

const create = async () => {
  nameError.value = !name.value.trim();
  if (nameError.value) return;
  creating.value = true;
  try {
    const { data } = await EvolutionInboxesApi.createInbox(name.value.trim());
    inboxId.value = data.inbox_id;
    stateTimer = setInterval(pollState, STATE_POLL_MS);
    scheduleQr();
  } catch (error) {
    const message = error?.response?.data?.error || error.message;
    useAlert(t('EVOLUTION_INBOX.CREATE_ERROR', { error: message }));
  } finally {
    creating.value = false;
  }
};

const requestPairingCode = async () => {
  const digits = phone.value.replace(/\D/g, '');
  if (!digits) return;
  clearTimeout(qrTimer);
  pairingLoading.value = true;
  pairingCode.value = '';
  try {
    const { data } = await EvolutionInboxesApi.qr(inboxId.value, digits);
    if (data.state === 'open') {
      onConnected();
      return;
    }
    pairingCode.value = data.pairing_code || '';
    if (!pairingCode.value) qrError.value = true;
  } catch {
    qrError.value = true;
  } finally {
    pairingLoading.value = false;
  }
};

const showPhoneForm = () => {
  usePhone.value = true;
  clearTimeout(qrTimer);
};

onMounted(async () => {
  try {
    const { data } = await EvolutionInboxesApi.status();
    configured.value = !!data.configured;
  } catch {
    configured.value = false;
  }
});

onBeforeUnmount(stopTimers);
</script>

<template>
  <div class="w-full h-full col-span-6 p-6">
    <PageHeader
      :header-title="t('EVOLUTION_INBOX.TITLE')"
      :header-content="t('EVOLUTION_INBOX.DESC')"
    />

    <p
      v-if="configured === false"
      class="p-3 text-sm rounded-lg bg-n-amber-3 text-n-amber-11"
    >
      {{ t('EVOLUTION_INBOX.NOT_CONFIGURED') }}
    </p>

    <form
      v-else-if="!inboxId"
      class="flex flex-col max-w-md"
      @submit.prevent="create"
    >
      <label :class="{ error: nameError }">
        {{ t('EVOLUTION_INBOX.NAME_LABEL') }}
        <input
          v-model="name"
          type="text"
          maxlength="100"
          :placeholder="t('EVOLUTION_INBOX.NAME_PLACEHOLDER')"
        />
        <span v-if="nameError" class="message">
          {{ t('EVOLUTION_INBOX.NAME_ERROR') }}
        </span>
      </label>
      <div class="mt-4">
        <NextButton
          type="submit"
          solid
          blue
          :is-loading="creating"
          :disabled="configured === null"
          :label="t('EVOLUTION_INBOX.SUBMIT')"
        />
      </div>
    </form>

    <div v-else class="flex flex-col items-start max-w-md gap-4">
      <div>
        <h3 class="mb-1 text-base font-medium text-n-slate-12">
          {{ t('EVOLUTION_INBOX.SCAN_TITLE') }}
        </h3>
        <p class="mb-0 text-sm text-n-slate-11">
          {{ t('EVOLUTION_INBOX.SCAN_STEPS') }}
        </p>
      </div>

      <div
        v-if="isConnected"
        class="p-3 text-sm font-medium rounded-lg bg-n-teal-3 text-n-teal-11"
      >
        {{ t('EVOLUTION_INBOX.STATE_OPEN') }}
      </div>

      <template v-else-if="!usePhone">
        <div
          class="flex items-center justify-center bg-white border rounded-xl size-72 border-n-weak"
        >
          <img
            v-if="qrcode"
            :src="qrcode"
            alt="QR code"
            class="size-64"
            data-testid="evolution-qrcode"
          />
          <Spinner v-else-if="qrLoading" />
          <p v-else class="px-6 text-sm text-center text-n-slate-11">
            {{
              qrPaused
                ? t('EVOLUTION_INBOX.QR_PAUSED')
                : t('EVOLUTION_INBOX.QR_ERROR')
            }}
          </p>
        </div>
        <p class="mb-0 text-xs text-n-slate-10">
          {{ t('EVOLUTION_INBOX.STATE_CONNECTING') }}
        </p>
        <div class="flex flex-wrap gap-2">
          <NextButton
            slate
            faded
            sm
            icon="i-lucide-refresh-cw"
            :label="t('EVOLUTION_INBOX.NEW_QR')"
            @click="restartQr"
          />
          <NextButton
            slate
            ghost
            sm
            icon="i-lucide-smartphone"
            :label="t('EVOLUTION_INBOX.USE_PHONE')"
            @click="showPhoneForm"
          />
        </div>
      </template>

      <form
        v-else
        class="flex flex-col w-full"
        @submit.prevent="requestPairingCode"
      >
        <label>
          {{ t('EVOLUTION_INBOX.PHONE_LABEL') }}
          <input
            v-model="phone"
            type="tel"
            :placeholder="t('EVOLUTION_INBOX.PHONE_PLACEHOLDER')"
          />
        </label>
        <div class="flex flex-wrap gap-2">
          <NextButton
            type="submit"
            solid
            blue
            sm
            :is-loading="pairingLoading"
            :label="t('EVOLUTION_INBOX.GET_CODE')"
          />
          <NextButton
            slate
            ghost
            sm
            icon="i-lucide-qr-code"
            :label="t('EVOLUTION_INBOX.NEW_QR')"
            @click="restartQr"
          />
        </div>
        <div v-if="pairingCode" class="mt-4">
          <p class="mb-2 text-sm text-n-slate-11">
            {{ t('EVOLUTION_INBOX.PAIRING_HINT') }}
          </p>
          <p
            class="mb-0 font-mono text-3xl font-semibold tracking-widest text-n-slate-12"
          >
            {{ formattedPairingCode }}
          </p>
          <p class="mt-2 mb-0 text-xs text-n-slate-10">
            {{ t('EVOLUTION_INBOX.STATE_CONNECTING') }}
          </p>
        </div>
      </form>
    </div>
  </div>
</template>
