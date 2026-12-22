# Hinweise für Claude

- Bei **jeder** Änderung an der App `MARKETING_VERSION` in `project.yml` hochzählen
  (neue Funktion: mittlere Stelle, z. B. 1.1.0 → 1.2.0; kleine Korrektur: letzte Stelle, z. B. 1.2.0 → 1.2.1)
  und die Tabelle „Versionen“ in `README.md` ergänzen.
- Eigene Namen (Variablen, Funktionen, Typen, Views) auf Englisch und mit großem Anfangsbuchstaben.
- Bauen und prüfen über GitHub Actions (Workflow „App bauen“); es gibt kein lokales Xcode.
- Der Nutzer programmiert nicht selbst in Swift: Erklärungen auf Deutsch und einfach halten.
