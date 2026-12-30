import { useState } from 'react';
import { useMutation } from '@tanstack/react-query';
import { useSearchParams } from 'react-router-dom';
import { Smartphone } from 'lucide-react';

import { Spinner } from '@/components/Spinner';
import { Button } from '@/components/ui/button';
import { api, errorMessage } from '@/lib/api';
import { t, Trans } from '@/lib/i18n';

const CALLBACK = 'condenser://auth';

function DeviceName({ name }: { name: string }) {
  return <span className="font-medium text-foreground">{name}</span>;
}

/**
 * Device-authorization page, cold-loaded by the iOS app inside an
 * ASWebAuthenticationSession: /authorize?device_name=<name>. Sits behind the app
 * cookie gate (AppLogin shows first when locked); confirming mints a device bearer
 * token and hands it back to the app via the condenser:// callback.
 */
export function AuthorizeView() {
  const [params] = useSearchParams();
  const deviceName = params.get('device_name')?.trim() || t('auth:authorize.unnamedDevice');
  const [done, setDone] = useState(false);

  const authorize = useMutation({
    mutationFn: () => api.createDevice(deviceName),
    onSuccess: ({ token, name }) => {
      setDone(true);
      window.location.href = `${CALLBACK}?token=${encodeURIComponent(token)}&name=${encodeURIComponent(name)}`;
    },
  });

  const deny = () => {
    window.location.href = `${CALLBACK}?error=denied`;
  };

  return (
    <div className="flex min-h-dvh items-center justify-center bg-background px-4">
      <div className="w-full max-w-sm text-center">
        <div className="mx-auto mb-4 flex size-12 items-center justify-center rounded-full bg-muted">
          <Smartphone className="size-6 text-muted-foreground" />
        </div>
        <h1 className="text-xl font-semibold tracking-tight">{t('auth:authorize.title')}</h1>
        <p className="mt-2 text-sm text-muted-foreground">
          <Trans i18nKey="auth:authorize.description" components={{ device: <DeviceName name={deviceName} /> }} />
        </p>
        {done ? (
          <p className="mt-6 text-sm text-muted-foreground">{t('auth:authorize.done')}</p>
        ) : (
          <div className="mt-6 space-y-2">
            <Button className="w-full" disabled={authorize.isPending} onClick={() => authorize.mutate()}>
              {authorize.isPending && <Spinner />}
              {t('auth:authorize.submit')}
            </Button>
            <Button variant="ghost" className="w-full" disabled={authorize.isPending} onClick={deny}>
              {t('cancel')}
            </Button>
            {authorize.isError && (
              <p className="text-sm text-destructive">{errorMessage(authorize.error, t('auth:authorize.failed'))}</p>
            )}
          </div>
        )}
      </div>
    </div>
  );
}
