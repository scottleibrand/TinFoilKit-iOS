import WebKit

enum ArchiveCollapsibleSections {
    static func install(in controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(
            source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true,
            in: .world(name: "Tinfoil Kit Archive Reader")
        ))
    }

    // The archive's content world stays disabled. This script reads only local markup
    // and adds native HTML controls for structures used by the published archives.
    private static let script = #"""
    (() => {
      if (location.protocol !== "zim:" || location.hostname !== "archive") return;

      const selector = ".mw-collapsible, table.collapsible, .NavFrame";
      const sections = [];
      let nextID = 0;

      function owned(root, selectorForChild) {
        return Array.from(root.querySelectorAll(selectorForChild))
          .filter(child => child.closest(selector) === root);
      }

      function structure(root) {
        if (root instanceof HTMLTableElement) {
          const rows = Array.from(root.rows);
          const heading = root.caption || rows[0]?.cells[0];
          if (!heading) return null;
          return { heading, targets: root.caption ? rows : rows.slice(1), append: true };
        }

        const targets = owned(root, root.matches(".NavFrame")
          ? ".NavContent"
          : ".mw-collapsible-content, .hidden-content");
        // Nested targets change visibility with their nearest target.
        const parts = targets.filter(part => !targets.some(other => other !== part && other.contains(part)));
        if (root.matches(".NavFrame")) {
          const heading = owned(root, ".NavHead")[0];
          return heading && parts.length ? { heading, targets: parts, append: true } : null;
        }
        if (parts.length) return { heading: parts[0], targets: parts, append: false };
        // A generic MediaWiki block has no separate title. Keep the control outside it.
        return { heading: root, targets: [root], append: false };
      }

      function label(root, attribute, fallback) {
        return root.getAttribute(attribute)?.trim().slice(0, 80) || fallback;
      }

      for (const root of document.querySelectorAll(selector)) {
        if (root === document.body || root === document.documentElement) continue;
        const layout = structure(root);
        if (!layout || !layout.targets.length) continue;

        const legacy = root.matches(".NavFrame, table.collapsible:not(.mw-collapsible)");
        const collapseClass = legacy ? "collapsed" : "mw-collapsed";
        const initiallyCollapsed = root.classList.contains(collapseClass);

        for (const old of owned(root, ".mw-collapsible-toggle, .NavToggle")) {
          old.style.setProperty("display", "none", "important");
        }

        const button = document.createElement("button");
        button.type = "button";
        button.setAttribute("data-tfk-collapse-toggle", "");
        button.style.setProperty("margin-inline", "0.4em");
        if (layout.targets.length === 1) {
          const target = layout.targets[0];
          if (!target.id) {
            let id;
            do { id = "tfk-section-" + ++nextID; } while (document.getElementById(id));
            target.id = id;
          }
          button.setAttribute("aria-controls", target.id);
        }
        if (layout.append) layout.heading.append(button);
        else layout.heading.before(button);

        const parts = layout.targets.map(element => {
          const display = element.style.getPropertyValue("display");
          return {
            element,
            display: initiallyCollapsed && display === "none" ? "" : display,
            priority: element.style.getPropertyPriority("display"),
            hidden: !initiallyCollapsed && element.hasAttribute("hidden"),
            ariaHidden: initiallyCollapsed && element.getAttribute("aria-hidden") === "true"
              ? null : element.getAttribute("aria-hidden")
          };
        });
        let isCollapsed;
        function setCollapsed(collapsed) {
          isCollapsed = collapsed;
          root.classList.toggle(collapseClass, collapsed);
          button.setAttribute("aria-expanded", String(!collapsed));
          button.textContent = collapsed
            ? label(root, "data-expandtext", "Show section")
            : label(root, "data-collapsetext", "Hide section");
          for (const part of parts) {
            part.element.toggleAttribute("hidden", collapsed || part.hidden);
            if (collapsed) {
              part.element.style.setProperty("display", "none", "important");
              part.element.setAttribute("aria-hidden", "true");
            } else {
              part.element.style.setProperty("display", part.display, part.priority);
              if (part.ariaHidden === null) part.element.removeAttribute("aria-hidden");
              else part.element.setAttribute("aria-hidden", part.ariaHidden);
            }
          }
        }
        button.addEventListener("click", () => setCollapsed(!isCollapsed));
        setCollapsed(initiallyCollapsed);
        sections.push({ parts, expand: () => { if (isCollapsed) { setCollapsed(false); return true; } return false; } });
      }

      if (!sections.length) return;
      function revealFragment() {
        if (!location.hash) return;
        let id;
        try { id = decodeURIComponent(location.hash.slice(1)); } catch { return; }
        const target = document.getElementById(id);
        if (!target) return;
        let expanded = false;
        for (const section of sections) {
          if (section.parts.some(part => part.element.contains(target)) && section.expand()) expanded = true;
        }
        if (expanded) requestAnimationFrame(() => target.scrollIntoView());
      }
      window.addEventListener("hashchange", revealFragment);
      revealFragment();
    })();
    """#
}
