import test from 'node:test';
import assert from 'node:assert/strict';
import { isScopedGrantPermission, teamGrantPermissions } from '../lib/master/team-grant-policy.ts';
test('only exact team permissions enter scoped grant request validation', () => {
  for (const entry of teamGrantPermissions) assert.equal(isScopedGrantPermission(entry.permission_key), true);
  for (const key of ['membership.*','membership.delete','membership.role.assign.global','master.manage','company.profile.manage',' membership.read']) assert.equal(isScopedGrantPermission(key), false);
  assert.equal(isScopedGrantPermission('transaction.treasury.read'), true);
});
test('role delegation stays branch-scoped while invitations and team reads use company scope', () => {
  assert.deepEqual(teamGrantPermissions.filter(x => x.scope === 'company').map(x => x.permission_key), ['membership.read','membership.invite','membership.manage']);
  assert.equal(teamGrantPermissions.find(x => x.permission_key === 'membership.role.assign').scope, 'branch');
});
