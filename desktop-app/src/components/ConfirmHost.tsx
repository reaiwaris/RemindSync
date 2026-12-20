import { useEffect, useState } from 'react';
import { useT } from '../i18n/useT';
import { subscribeConfirm, type ConfirmRequest } from '../state/confirm';
import { Button, Modal } from './primitives';

/** 只在 App 根上挂一次；所有 confirm 都从这里弹同一个样式的 Modal。 */
export function ConfirmHost() {
  const t = useT();
  const [request, setRequest] = useState<ConfirmRequest | null>(null);

  useEffect(() => subscribeConfirm(setRequest), []);

  if (!request) return null;

  const close = (value: boolean) => {
    const current = request;
    setRequest(null);
    current.resolve(value);
  };

  return (
    <Modal
      title={request.title}
      onClose={() => close(false)}
      footer={
        <>
          <Button variant="text" onClick={() => close(false)}>
            {request.cancelLabel ?? t('common.cancel')}
          </Button>
          <Button variant={request.danger ? 'danger' : 'primary'} onClick={() => close(true)}>
            {request.confirmLabel ?? t('common.confirm')}
          </Button>
        </>
      }
    >
      <div className="confirm-message">{request.message}</div>
    </Modal>
  );
}
