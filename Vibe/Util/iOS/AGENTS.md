# Util/iOS (UIKit only)

The UIKit half of `Vibe/Util/`, under the parent's admission test: **no feature**. The AppKit mirror is `Util/Mac/`.

The UIKit helpers another app could use, such as `UIImage+Blur` and `UIImage+DominantColor`, are in vibe-libs' `core/Graphics`, and its `AGENTS.md` describes them.

- **`UIViewController+Alert`**: `vibePresentAlertWithTitle:message:` shows an alert with one OK button. `vibeTopmostPresenter` is what an alert goes over: the top of the receiver's presentation stack, past one being dismissed. Every iOS screen uses them.
