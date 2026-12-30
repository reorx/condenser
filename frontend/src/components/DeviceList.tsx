import { useState } from 'react';
import { useMutation, useQuery } from '@tanstack/react-query';
import { Smartphone, Trash2 } from 'lucide-react';
import { toast } from 'sonner';

import { ConfirmDialog } from '@/components/ConfirmDialog';
import { Spinner } from '@/components/Spinner';
import { Button } from '@/components/ui/button';
import { api, errorMessage } from '@/lib/api';
import { relativeLabel } from '@/lib/format';
import { t } from '@/lib/i18n';
import { queryClient } from '@/lib/queryClient';
import type { Device } from '@/lib/types';

function lastSeenLabel(device: Device): string {
  return device.last_seen_at
    ? t('settings:devices.lastActive', { when: relativeLabel(device.last_seen_at) })
    : t('settings:devices.neverUsed');
}

function DeviceRow({ device, onRevoke }: { device: Device; onRevoke: (device: Device) => void }) {
  return (
    <div className="flex items-center gap-2 text-sm">
      <Smartphone className="size-4 shrink-0 text-muted-foreground" />
      <div className="min-w-0 flex-1">
        <div className="truncate">{device.name}</div>
        <div className="text-xs text-muted-foreground">{lastSeenLabel(device)}</div>
      </div>
      <Button
        variant="ghost"
        size="icon"
        className="size-7 text-muted-foreground hover:text-destructive"
        title={t('settings:devices.revoke')}
        onClick={() => onRevoke(device)}
      >
        <Trash2 className="size-4" />
      </Button>
    </div>
  );
}

/** Authorized devices (bearer-token clients) with revocation; shown in SettingsDialog. */
export function DeviceList() {
  const [revoking, setRevoking] = useState<Device | null>(null);
  const devices = useQuery({ queryKey: ['devices'], queryFn: api.listDevices });

  const revoke = useMutation({
    mutationFn: (device: Device) => api.deleteDevice(device.id),
    onSuccess: () => {
      setRevoking(null);
      queryClient.invalidateQueries({ queryKey: ['devices'] });
    },
    onError: (e) => toast.error(errorMessage(e, t('settings:devices.revokeFailed'))),
  });

  if (devices.isPending) return <Spinner />;
  if (devices.isError || devices.data.length === 0) {
    return <p className="text-sm text-muted-foreground">{t('settings:devices.empty')}</p>;
  }

  return (
    <div className="space-y-2">
      {devices.data.map((d) => (
        <DeviceRow key={d.id} device={d} onRevoke={setRevoking} />
      ))}
      <ConfirmDialog
        open={revoking !== null}
        onOpenChange={(o) => !o && setRevoking(null)}
        title={t('settings:devices.revokeTitle', { name: revoking?.name ?? t('settings:devices.genericName') })}
        description={t('settings:devices.revokeDescription')}
        destructive
        confirmLabel={t('settings:devices.revokeConfirm')}
        pending={revoke.isPending}
        onConfirm={() => revoking && revoke.mutate(revoking)}
      />
    </div>
  );
}
