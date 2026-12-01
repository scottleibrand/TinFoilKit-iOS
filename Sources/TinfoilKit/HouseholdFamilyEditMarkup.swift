import Foundation

enum HouseholdFamilyEditMarkup {
    static func html(_ form: HouseholdFamilyEditForm) -> String {
        guard form.notes != nil || form.pins != nil else { return "" }
        var fields = ""
        if let notes = form.notes {
            fields += """
                <form method="post" data-operation="notes">
                <label for="family-edit-notes">Shared notes</label>
                <textarea id="family-edit-notes" name="notes" rows="7">
                \(escape(notes))</textarea>
                <button type="submit" data-family-edit-action>Save notes</button>
                <p data-family-edit-status role="status"></p>
                </form>
                """
        }
        if let pins = form.pins {
            fields += "<h3>Shared pins</h3>"
            for pin in pins {
                fields += "<details><summary>Edit \(escape(pin.name))</summary>\(pinForm(pin))</details>"
            }
            if pins.count < 1_000 {
                fields += pinForm(nil)
            } else {
                fields += "<p>Remove a pin before adding another.</p>"
            }
        }
        return """
            <noscript><p>Editing shared household information requires JavaScript.</p></noscript>
            <section id="family-edit" data-revision="\(form.revision.uuidString)" hidden>
            <h2>Edit household information</h2>
            \(fields)
            <button type="button" id="family-edit-reload" hidden>Reload household information</button>
            </section>
            """
    }

    private static func pinForm(_ pin: HouseholdPlace?) -> String {
        let prefix = "family-pin-\(pin?.id.uuidString ?? "new")"
        let id = pin.map { " data-pin-id=\"\($0.id.uuidString)\"" } ?? ""
        let operation = pin == nil ? "addPin" : "updatePin"
        let action = pin == nil ? "Add pin" : "Save pin"
        let title = pin == nil ? "New pin" : "Pin details"
        let remove = pin == nil ? "" : """
            <button type="button" data-family-edit-action data-remove-pin>Remove pin</button>
            """
        let latitude = pin.map { String($0.latitude) } ?? ""
        let longitude = pin.map { String($0.longitude) } ?? ""
        return """
            <form method="post" data-operation="\(operation)"\(id)>
            <fieldset><legend>\(title)</legend>
            <label for="\(prefix)-name">Pin name</label>
            <input id="\(prefix)-name" name="name" value="\(escape(pin?.name ?? ""))" required>
            <label for="\(prefix)-note">Pin note</label>
            <textarea id="\(prefix)-note" name="note" rows="3">
            \(escape(pin?.note ?? ""))</textarea>
            <label for="\(prefix)-latitude">Latitude</label>
            <input id="\(prefix)-latitude" name="latitude" type="number" step="any" min="-90" max="90" value="\(latitude)" required>
            <label for="\(prefix)-longitude">Longitude</label>
            <input id="\(prefix)-longitude" name="longitude" type="number" step="any" min="-180" max="180" value="\(longitude)" required>
            <button type="submit" data-family-edit-action>\(action)</button>
            \(remove)
            <p data-family-edit-status role="status"></p>
            </fieldset>
            </form>
            """
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
            .replacingOccurrences(of: "\r", with: "&#13;")
    }

    static let script = #"""
        {
            const editor = document.querySelector("#family-edit");
            if (editor) {
                const reload = editor.querySelector("#family-edit-reload");
                const buttons = editor.querySelectorAll("[data-family-edit-action]");
                let saving = false;
                let stale = false;
                const scalarCount = text => [...text].length;
                const multilineText = text => !/\p{Cc}/u.test(text.replace(/[\r\n\t]/g, ""));
                const setLocked = locked => {
                    buttons.forEach(button => { button.disabled = locked; });
                    editor.querySelectorAll("input, textarea").forEach(field => { field.readOnly = locked; });
                };
                const feedback = form => form.querySelector("[data-family-edit-status]");

                async function save(form, changes) {
                    if (saving || stale) return;
                    const notice = feedback(form);
                    const body = JSON.stringify({ revision: editor.dataset.revision, ...changes });
                    if (new TextEncoder().encode(body).length > \#(HouseholdFamilyEditRequest.maximumBodyBytes)) {
                        notice.textContent = "This change is too large to save. Shorten the text and try again.";
                        return;
                    }

                    saving = true;
                    setLocked(true);
                    notice.textContent = "Saving…";
                    try {
                        const response = await fetch(location.pathname, {
                            method: "POST", mode: "same-origin", credentials: "same-origin", redirect: "error",
                            headers: { "X-Tinfoil-Family-Edit": "1", "Content-Type": "application/json" },
                            body
                        });
                        if (response.status === 200) {
                            stale = true;
                            notice.textContent = "Saved. Loading the updated household…";
                            location.reload();
                        } else if (response.status === 409) {
                            stale = true;
                            notice.textContent = "The household changed while you were editing. Copy any draft you want to keep, then reload to see the latest version.";
                            notice.after(reload);
                            reload.hidden = false;
                            reload.focus();
                        } else if ([401, 403, 404].includes(response.status)) {
                            notice.textContent = "Editing is unavailable. Check with the person hosting the household share.";
                        } else if (response.status === 413) {
                            notice.textContent = "This change is too large to save. Shorten the text and try again.";
                        } else if (response.status === 400 || response.status === 422) {
                            notice.textContent = "The host could not accept these fields. Check your values and try again.";
                        } else {
                            notice.textContent = "The host could not save this change. Try again.";
                        }
                    } catch {
                        notice.textContent = "Could not reach the household host. Check your connection and try again.";
                    } finally {
                        saving = false;
                        setLocked(stale);
                    }
                }

                reload.addEventListener("click", () => location.reload());
                editor.querySelectorAll("form[data-operation]").forEach(form => {
                    form.addEventListener("submit", event => {
                        event.preventDefault();
                        const operation = form.dataset.operation;
                        const notice = feedback(form);
                        if (operation === "notes") {
                            const notes = form.elements.notes.value;
                            if (scalarCount(notes) > 100000 || !multilineText(notes)) {
                                notice.textContent = "Use up to 100,000 characters of plain text for shared notes.";
                                return;
                            }
                            save(form, { operation, notes });
                            return;
                        }

                        const name = form.elements.name.value.trim();
                        const note = form.elements.note.value;
                        const latitude = form.elements.latitude.valueAsNumber;
                        const longitude = form.elements.longitude.valueAsNumber;
                        if (!name || scalarCount(name) > 200 || /[\p{Cc}\p{Zl}\p{Zp}]/u.test(name)) {
                            notice.textContent = "Enter a pin name of up to 200 characters on one line.";
                        } else if (scalarCount(note) > 5000 || !multilineText(note)) {
                            notice.textContent = "Use up to 5,000 characters of plain text for the pin note.";
                        } else if (!Number.isFinite(latitude) || latitude < -90 || latitude > 90 ||
                                   !Number.isFinite(longitude) || longitude < -180 || longitude > 180) {
                            notice.textContent = "Enter a latitude from −90 to 90 and a longitude from −180 to 180.";
                        } else {
                            const pin = { name, note, latitude, longitude };
                            if (operation === "updatePin") {
                                save(form, { operation, pinID: form.dataset.pinId, pin });
                            } else {
                                save(form, { operation, pin });
                            }
                        }
                    });
                    form.querySelector("[data-remove-pin]")?.addEventListener("click", () => {
                        if (!saving && !stale && confirm("Remove this pin from the shared household?")) {
                            save(form, { operation: "removePin", pinID: form.dataset.pinId });
                        }
                    });
                });
                editor.hidden = false;
            }
        }
        """#
}
