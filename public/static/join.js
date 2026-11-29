// The journal accepts a space reference with one authority, one type and one key.
export function spaceFromHash(hash) {
    const match = /^#at:space\/did:(?:plc|web):[A-Za-z0-9._:%-]{1,2048}\/([A-Za-z0-9._:~-]+)\/[A-Za-z0-9._:~-]+$/.exec(hash);
    return match && match[0] === hash && match[1].includes(".") ? hash.slice(1) : null;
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
