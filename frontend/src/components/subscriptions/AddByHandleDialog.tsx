import { useState } from 'react';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { toast } from 'sonner';

import { Spinner } from '@/components/Spinner';
import { Button } from '@/components/ui/button';
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import { api, errorMessage } from '@/lib/api';
import { t } from '@/lib/i18n';

interface AddByHandleDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
}

export function AddByHandleDialog({ open, onOpenChange }: AddByHandleDialogProps) {
  const qc = useQueryClient();
  const [handle, setHandle] = useState('');

  const add = useMutation({
    mutationFn: () => api.addSubscription(handle.trim()),
    onSuccess: (res) => {
      setHandle('');
      qc.invalidateQueries({ queryKey: ['subscriptions'] });
      qc.invalidateQueries({ queryKey: ['sources'] });
      qc.invalidateQueries({ queryKey: ['timeline'] });
      const name = res.title ?? res.username ?? t('subscriptions:telegram.genericChannel');
      toast.success(t('subscriptions:telegram.subscribed', { name }));
      onOpenChange(false);
    },
  });

  return (
    <Dialog
      open={open}
      onOpenChange={(next) => {
        if (!next) {
          setHandle('');
          add.reset();
        }
        onOpenChange(next);
      }}
    >
      <DialogContent className="sm:max-w-sm">
        <DialogHeader>
          <DialogTitle>{t('subscriptions:telegram.addByHandle')}</DialogTitle>
          <DialogDescription>{t('subscriptions:telegram.addByHandleDescription')}</DialogDescription>
        </DialogHeader>

        <form
          className="space-y-2"
          onSubmit={(e) => {
            e.preventDefault();
            if (handle.trim()) add.mutate();
          }}
        >
          <Input
            value={handle}
            onChange={(e) => setHandle(e.target.value)}
            placeholder={t('subscriptions:telegram.handlePlaceholder')}
            autoFocus
            aria-invalid={!!add.error}
          />
          {add.error && (
            <p className="text-xs text-destructive">{errorMessage(add.error, t('subscriptions:subscribeFailed'))}</p>
          )}
          <Button type="submit" className="w-full" disabled={!handle.trim() || add.isPending}>
            {add.isPending ? <Spinner /> : t('subscriptions:subscribe')}
          </Button>
        </form>
      </DialogContent>
    </Dialog>
  );
}
