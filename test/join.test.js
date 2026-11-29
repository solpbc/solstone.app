import test from 'node:test';
import assert from 'node:assert/strict';
import { showInvite, spaceFromHash } from '../public/static/join.js';

const space = 'at:space/did:plc:alice/app.solstone.memory.shared/3n2wamhgx6k2n';

test('accepts only a space reference with a supported authority', () => {
    for (const address of [space, 'at:space/did:web:example.org%3A443/app.example.shared/self']) {
        assert.equal(spaceFromHash('#' + address), address);
    }
    for (const fragment of ['', space, '#at://alice.test/a/b', '#' + space + '/writer/record/key',
        '#at:space/alice.test/app.example.shared/key', '#at:space/did:plc:alice/type/key',
        '#at:space/did:plc:alice/app.example.shared/', '#' + space + '?next=elsewhere',
        '#' + space + '\n', '#at:space/did:plc:/app.example.shared/key',
        '#at:space/did:plc:alice/./key', '#at:space/did:plc:alice/../key',
        '#at:space/did:plc:alice/a..b/key', '#at:space/did:plc:alice/.a/key',
        '#at:space/did:plc:alice/a./key', '#at:space/did:plc:alice/a:b.c/key',
        '#at:space/did:plc:alice/app.example.shared/.', '#at:space/did:plc:alice/app.example.shared/..',
        '#at:space/did:plc:alice/' + 'a.'.repeat(160) + 'b/key',
        '#at:space/did:plc:alice/app.example.shared/' + 'k'.repeat(513)]) {
        assert.equal(spaceFromHash(fragment), null, fragment);
    }
});

function page(writeText) {
    const elements = Object.fromEntries(['invite', 'invalid', 'open', 'copy', 'status', 'address']
        .map(id => [id, { removeAttribute(key) { delete this[key]; }, addEventListener(type, cb) { this[type] = cb; } }]));
    elements.status.dataset = { copied: 'success', manual: 'manual' };
    const window = { location: { hash: '#' + space }, navigator: { clipboard: { writeText } },
        addEventListener(type, cb) { this[type] = cb; } };
    showInvite(window, { getElementById: id => elements[id] });
    return { window, ...elements };
}

test('opens or copies the exact reference and clears it when the invite changes', async () => {
    let copied;
    const ui = page(text => { copied = text; });
    assert.equal(ui.invite.hidden, false);
    const link = new URL(ui.open.href);
    assert.equal(link.protocol, 'solstone:');
    assert.equal(link.hostname + link.pathname, 'social/join');
    assert.equal(link.searchParams.get('space'), space);
    await ui.copy.click();
    assert.equal(copied, space);
    assert.equal(ui.status.textContent, 'success');
    ui.window.location.hash = '';
    ui.window.hashchange();
    assert.equal(ui.invite.hidden, true);
    assert.equal(ui.invalid.hidden, false);
    assert.equal(ui.open.href, undefined);
    assert.equal(ui.status.textContent, '');
});

test('makes the address available for manual copying if clipboard access fails', async () => {
    const ui = page(() => Promise.reject(new Error('clipboard unavailable')));
    await ui.copy.click();
    assert.equal(ui.address.hidden, false);
    assert.equal(ui.address.textContent, space);
    assert.equal(ui.status.textContent, 'manual');
    ui.window.location.hash = '#invalid';
    ui.window.hashchange();
    assert.equal(ui.address.textContent, '');
});
