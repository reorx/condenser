import { useState } from 'react';
import { AtSign, Search } from 'lucide-react';

import { Spinner } from '@/components/Spinner';
import { AddByHandleDialog } from '@/components/subscriptions/AddByHandleDialog';
import { BrowseChannelsDialog } from '@/components/subscriptions/BrowseChannelsDialog';
import { SubscriptionRow } from '@/components/subscriptions/SubscriptionRow';
import { Button } from '@/components/ui/button';
import { useSubscriptions } from '@/hooks/useSubscriptions';
import { t } from '@/lib/i18n';

/** The Telegram tab on the Subscriptions page: browse/add actions + the channel list. */
export function TelegramSection() {
  const { data: subs, isPending } = useSubscriptions();
  const [browseOpen, setBrowseOpen] = useState(false);
  const [addOpen, setAddOpen] = useState(false);

  return (
    <section>
      <div className="flex flex-col gap-3 px-4 py-3 sm:flex-row sm:items-start sm:justify-between sm:px-5">
        <p className="text-xs text-muted-foreground">{t('subscriptions:telegram.description')}</p>
        <div className="flex shrink-0 gap-2">
          <Button variant="outline" size="sm" onClick={() => setBrowseOpen(true)}>
            <Search className="size-4" />
            {t('subscriptions:telegram.browse')}
          </Button>
          <Button variant="outline" size="sm" onClick={() => setAddOpen(true)}>
            <AtSign className="size-4" />
            {t('subscriptions:telegram.addByHandle')}
          </Button>
        </div>
      </div>

      <BrowseChannelsDialog open={browseOpen} onOpenChange={setBrowseOpen} />
      <AddByHandleDialog open={addOpen} onOpenChange={setAddOpen} />

      {isPending ? (
        <div className="flex justify-center py-16">
          <Spinner className="size-5 text-muted-foreground" />
        </div>
      ) : (
        <ul className="divide-y divide-border/50">
          {(subs ?? []).map((s) => (
            <SubscriptionRow key={s.channel_id} sub={s} />
          ))}
          {(subs ?? []).length === 0 && (
            <li className="px-4 py-16 text-center text-sm text-muted-foreground">
              {t('subscriptions:telegram.empty')}
            </li>
          )}
        </ul>
      )}
    </section>
  );
}
