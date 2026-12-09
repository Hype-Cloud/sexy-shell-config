# SSC Design Principles

*Lower the learning curve, not the capabilities.*

These principles guide the development of SSC. They complement each other, with security, privacy and user control forming non-negotiable boundaries.

## 1. User-centered experience

Simplicity and a smooth user experience are core requirements, not finishing touches. Complexity belongs in the implementation, not in the user's workflow.

Style output by meaning, consistently in every shell and installer: a heading, a command to type, an explanation, a success, a warning and an error each look the same wherever they appear, and the words carry the meaning without color. `docs/COLORS.md` is the single specification of these roles.

## 2. Keep it fast

Keep shell startup fast, responsive and lightweight. Avoid unnecessary processes, blocking operations, network requests and background work. Measure the performance impact of new features and prevent unnecessary regressions.

## 3. Respect the user's environment

SSC adapts to the user, not the other way around. Preserve existing aliases, commands and personal configurations. When a conflict occurs, SSC should yield rather than disrupt the user's workflow. Intentional changes to standard command behavior must be documented and reversible.

## 4. Minimally invasive and reversible

Back up before making changes. The original shell configuration must be recoverable with one command. Clearly identify components installed by SSC and provide safe, optional cleanup instructions. Never automatically remove unrelated software or user data. The user remains in control.

## 5. Ask only when it matters

Do not burden users with irrelevant questions, warnings or decisions. Ask only when their input is genuinely needed. Handle routine operations automatically without compromising informed consent.

## 6. Security and privacy

Verify downloaded software, minimize privileges and treat external input as untrusted. Never compromise security or user control for convenience.

No telemetry. No unnecessary network requests. No hidden or unauthorized changes.

## 7. Native first

Use native software and architectures wherever possible. Emulation is a fallback, not a default, and is acceptable only on platforms where SSC explicitly supports it. Never introduce unnecessary compatibility layers. Apple Silicon support must remain independent of Rosetta.

## 8. Build on what works

Do not reinvent the wheel when a reliable solution already exists. Learn from established open-source projects and reuse proven solutions where they genuinely benefit SSC.

Respect license compatibility, preserve required license notices and always credit the original authors when adapting or incorporating their work. Never compromise SSC's principles merely to reuse code.

## 9. Built to evolve

Keep the code clean, understandable, modular and testable. Prefer reusable logic, platform profiles, configuration and variables over scattered hardcoded platform-specific behavior. Adding support for new platforms should not require rewriting the core.

Maintain accurate documentation alongside the code. Changes to functionality, architecture or user-facing behavior must include relevant documentation updates.

Keep solutions as simple as possible, but as extensible as necessary. Avoid unnecessary dependencies, duplication and overengineering.

Zsh is SSC's primary shell and reference experience; PowerShell 7 is a supported native companion. Aim for equivalent core capabilities in each shell, with its own conventions rather than identical implementations. When a feature has no practical native equivalent in a shell, ship it where it works, document the limitation and keep it out of that shell's help, tips and menus. Parity never justifies emulation or extra frameworks, and it never excuses broken core functionality or a security, restore or data-loss regression in any shell.

SSC exists to make the terminal more accessible and capable — never to get in the user's way.
