// The journal accepts a space reference with one authority, one NSID space type and one key.
const MAX_HASH_LENGTH = 8192;
const MAX_NSID_LENGTH = 317;
const MAX_SKEY_LENGTH = 512;
const DID_RE = /^did:(?:plc|web):[A-Za-z0-9._:%-]{1,2048}$/;
const NSID_RE = /^[a-zA-Z](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$/;
const SKEY_RE = /^[A-Za-z0-9._:~-]{1,512}$/;

export function spaceFromHash(hash) {
    if (typeof hash !== "string" || hash.length === 0 || hash.length > MAX_HASH_LENGTH || !hash.startsWith("#at:space/")) {
        return null;
    }
    const space = hash.slice(1);
    const parts = space.slice("at:space/".length).split("/");
    if (parts.length !== 3) return null;
    const [did, spaceType, skey] = parts;
    if (!DID_RE.test(did)) return null;
    if (spaceType.length > MAX_NSID_LENGTH || !NSID_RE.test(spaceType)) return null;
    if (skey.length > MAX_SKEY_LENGTH || skey === "." || skey === ".." || !SKEY_RE.test(skey)) return null;
    return space;
}

export function showInvite(window, document) {
    const invite = document.getElementById("invite");
    const invalid = document.getElementById("invalid");
    const open = document.getElementById("open");
    const copy = document.getElementById("copy");
    const status = document.getElementById("status");
    const address = document.getElementById("address");

    function render() {
        const space = spaceFromHash(window.location.hash);
        invite.hidden = !space;
        invalid.hidden = Boolean(space);
        if (space) open.href = "solstone://social/join?space=" + encodeURIComponent(space);
        else open.removeAttribute("href");
        address.textContent = "";
        address.hidden = true;
        status.textContent = "";
    }

    copy.addEventListener("click", async () => {
        const space = spaceFromHash(window.location.hash);
        if (!space) return;
        try {
            await window.navigator.clipboard.writeText(space);
            if (space === spaceFromHash(window.location.hash)) {
                status.textContent = status.dataset.copied;
            }
        } catch {
            if (space === spaceFromHash(window.location.hash)) {
                address.textContent = space;
                address.hidden = false;
                status.textContent = status.dataset.manual;
            }
        }
    });

    window.addEventListener("hashchange", render);
    render();
}

if (typeof window !== "undefined") showInvite(window, document);
