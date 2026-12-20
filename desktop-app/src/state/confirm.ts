/**
 * 全站统一的确认弹窗。
 *
 * 原生 window.confirm 在 Windows / Android 上长成系统对话框，和应用的弹窗
 * 不是一套东西。调用方只 await 一个布尔值，真正的 Modal 由 ConfirmHost 画。
 */

export interface ConfirmOptions {
  title: string;
  message: string;
  confirmLabel?: string;
  cancelLabel?: string;
  danger?: boolean;
}

export type ConfirmRequest = ConfirmOptions & { resolve: (value: boolean) => void };

type Listener = (request: ConfirmRequest | null) => void;

let listener: Listener | null = null;

export function subscribeConfirm(next: Listener): () => void {
  listener = next;
  return () => {
    if (listener === next) listener = null;
  };
}

export function askConfirm(options: ConfirmOptions): Promise<boolean> {
  return new Promise((resolve) => {
    if (!listener) {
      resolve(window.confirm(options.message));
      return;
    }
    listener({ ...options, resolve });
  });
}
