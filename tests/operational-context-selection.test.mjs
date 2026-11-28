import assert from 'node:assert/strict';
import test from 'node:test';
import { selectOperationalContext } from '../lib/companies/operational-context-selection.ts';

const a1 = { tenantId: 'company-a', branchId: 'branch-a1', label: 'A1' };
const a2 = { tenantId: 'company-a', branchId: 'branch-a2', label: 'A2' };
const b1 = { tenantId: 'company-b', branchId: 'branch-b1', label: 'B1' };
const contexts = [a1, a2, b1];

test('initial navigation may default, explicit company and branch select only matching authorized context', () => {
  assert.equal(selectOperationalContext(contexts, {}), a1);
  assert.equal(selectOperationalContext(contexts, { empresa: 'company-b' }), b1);
  assert.equal(selectOperationalContext(contexts, { filial: 'branch-a2' }), a2);
  assert.equal(selectOperationalContext(contexts, { empresa: 'company-a', filial: 'branch-a2' }), a2);
  assert.equal(selectOperationalContext([], {}), undefined);
});

test('unknown company or branch never falls back to another authorized context', () => {
  for (const search of [
    { empresa: 'company-unauthorized' },
    { filial: 'branch-unauthorized' },
    { empresa: 'company-unauthorized', filial: 'branch-a1' },
    { empresa: 'company-a', filial: 'branch-unauthorized' },
    { empresa: 'company-unauthorized', filial: 'branch-unauthorized' },
  ]) assert.equal(selectOperationalContext(contexts, search), undefined);
});

test('company and branch belonging to different authorized companies are rejected together', () => {
  assert.equal(selectOperationalContext(contexts, { empresa: 'company-a', filial: 'branch-b1' }), undefined);
  assert.equal(selectOperationalContext(contexts, { empresa: 'company-b', filial: 'branch-a2' }), undefined);
});

test('empty, malformed and repeated explicit parameters cannot silently select a default', () => {
  for (const value of ['', ' ', ['company-a'], ['branch-a1'], null, 1, {}]) {
    assert.equal(selectOperationalContext(contexts, { empresa: value }), undefined);
    assert.equal(selectOperationalContext(contexts, { filial: value }), undefined);
  }
  assert.deepEqual(contexts, [a1, a2, b1]);
});

test('branch-restricted sessions cannot select another branch in the same company', () => {
  assert.equal(selectOperationalContext([a1], { empresa: 'company-a', filial: 'branch-a2' }), undefined);
  assert.equal(selectOperationalContext([a1], { empresa: 'company-a', filial: 'branch-a1' }), a1);
});
