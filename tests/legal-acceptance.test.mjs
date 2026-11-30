import test from 'node:test';
import assert from 'node:assert/strict';
import { legalApproved, legalVersion, termsContent, privacySections, resolveLegalSections } from '../lib/legal/documents.ts';
test('owner-approved version preserves rights and does not grant operating access', () => {
  assert.equal(legalApproved, true);
  assert.equal(legalVersion, '2026-11-30-v1');
  assert.doesNotMatch(termsContent, /minuta|beta|experimental/i);
  assert.match(termsContent, /não concedem permissões/);
  assert.match(termsContent, /sem multa/);
  assert.ok(privacySections.some(([, body]) => body.includes('não é consentimento')));
  assert.ok(privacySections.some(([, body]) => body.includes('ainda não foi comprovado')));
});
test('profile resolution treats inserted values as text and exposes missing configuration', () => {
  assert.deepEqual(resolveLegalSections([['Identity','{{name}} / {{postalCode}}']], {name:'Test {{support}}'}), [['Identity','Test {{support}} / PENDENTE DE CONFIRMAÇÃO']]);
});
