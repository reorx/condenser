import { useEffect, useState } from 'react';
import { useMutation } from '@tanstack/react-query';
import { Circle, Lock, LogIn, LogOut, Minus, Monitor, Moon, Phone, Puzzle, Sun } from 'lucide-react';
import { Link } from 'react-router-dom';
import { toast } from 'sonner';

import { ConfirmDialog } from '@/components/ConfirmDialog';
import { DeviceList } from '@/components/DeviceList';
import { LanguageOption } from '@/components/LanguageOption';
import { SegmentedOption } from '@/components/SegmentedOption';
import { Button } from '@/components/ui/button';
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import { Switch } from '@/components/ui/switch';
import { useAppMeta, useSetContentLanguage, useSetForwardChannel, useSetLanguages } from '@/hooks/useAppMeta';
import { useTgStatus } from '@/hooks/useTgStatus';
import { useVibeReader } from '@/hooks/useVibeReader';
import { api } from '@/lib/api';
import { t, type TextKey } from '@/lib/i18n';
import { readLanguagePreference, setLanguagePreference } from '@/lib/language';
import { VIBE_READER_NAME } from '@/lib/names';
import { OPEN_LANGUAGES } from '@/lib/openLanguages';
import { queryClient, TG_STATUS_KEY } from '@/lib/queryClient';
import { sourceLabel } from '@/lib/sources';
import { type Theme, useTheme } from '@/lib/theme';
import { type UnreadIndicatorMode, useUnreadIndicator } from '@/lib/unreadIndicator';

const THEME_OPTIONS: { value: Theme; labelKey: TextKey; icon: typeof Sun }[] = [
  { value: 'light', labelKey: 'settings:appearance.light', icon: Sun },
  { value: 'dark', labelKey: 'settings:appearance.dark', icon: Moon },
  { value: 'system', labelKey: 'settings:appearance.system', icon: Monitor },
];

const UNREAD_OPTIONS: { value: UnreadIndicatorMode; labelKey: TextKey; icon: typeof Circle }[] = [
  { value: 'divider', labelKey: 'settings:unreadMarker.divider', icon: Minus },
  { value: 'dot', labelKey: 'settings:unreadMarker.dot', icon: Circle },
];

/** Languages For You can be filtered to (primary subtags). The backend accepts any 2-3
 *  letter code, so growing this list is a constant edit, not a schema change. */
const TWEET_LANGUAGES = ['zh', 'en', 'ja', 'ko'] as const;

/** The one line that tells "no extension" from "extension, link off" from
 *  "extension at a protocol version we don't speak". */
function vibeReaderStatusText(s: { available: boolean; linked: boolean; version: number | null }): string {
  if (s.available) return s.linked ? t('settings:vibeReader.linked') : t('settings:vibeReader.unlinked');
  if (s.version != null) return t('settings:vibeReader.versionMismatch', { version: s.version });
  return t('settings:vibeReader.notDetected');
}

function SectionLabel({ children }: { children: React.ReactNode }) {
  return <div className="text-xs font-medium tracking-wide text-muted-foreground/70 uppercase">{children}</div>;
}

/** The device's UI language and the server's writing language. Only worth showing once
 *  there is a second language to pick, so `SettingsDialog` gates it on `OPEN_LANGUAGES`. */
function LanguageSettings() {
  const preference = readLanguagePreference();
  const meta = useAppMeta();
  const setContentLanguage = useSetContentLanguage();

  return (
    <>
      <div className="space-y-2">
        <SectionLabel>{t('settings:displayLanguage.title')}</SectionLabel>
        <div className="grid grid-cols-3 gap-1.5">
          <SegmentedOption
            label={t('settings:displayLanguage.system')}
            active={preference === 'system'}
            onClick={() => setLanguagePreference('system')}
          />
          {OPEN_LANGUAGES.map((language) => (
            <SegmentedOption
              key={language}
              label={t(`displayLanguageName.${language}`)}
              active={preference === language}
              onClick={() => setLanguagePreference(language)}
            />
          ))}
        </div>
      </div>

      <div className="space-y-2">
        <SectionLabel>{t('settings:contentLanguage.title')}</SectionLabel>
        <div className="grid grid-cols-2 gap-1.5">
          {OPEN_LANGUAGES.map((language) => (
            <SegmentedOption
              key={language}
              label={t(`displayLanguageName.${language}`)}
              active={(meta.data?.content_language ?? 'zh') === language}
              onClick={() => setContentLanguage.mutate(language)}
            />
          ))}
        </div>
        <p className="text-xs text-muted-foreground">{t('settings:contentLanguage.hint')}</p>
      </div>
    </>
  );
}

export function SettingsDialog({ open, onOpenChange }: { open: boolean; onOpenChange: (o: boolean) => void }) {
  const { data: status } = useTgStatus();
  const tgConnected = status?.status === 'authorized';
  const { theme, setTheme } = useTheme();
  const { mode: unreadMode, setMode: setUnreadMode } = useUnreadIndicator();
  const [confirmTgLogout, setConfirmTgLogout] = useState(false);

  const vibe = useVibeReader();

  const meta = useAppMeta();
  const setForward = useSetForwardChannel();
  const setLanguages = useSetLanguages();
  const languages = meta.data?.languages ?? [];
  const toggleLanguage = (code: string) =>
    setLanguages.mutate(languages.includes(code) ? languages.filter((c) => c !== code) : [...languages, code]);
  const [forwardChannel, setForwardChannel] = useState('');
  // Sync the input from the server value on load and on every reopen (drops unsaved edits).
  useEffect(() => {
    setForwardChannel(meta.data?.forward_channel ?? '');
  }, [meta.data?.forward_channel, open]);
  const forwardDirty = forwardChannel.trim() !== (meta.data?.forward_channel ?? '');

  const tgLogout = useMutation({
    mutationFn: () => api.tgLogout(),
    onSuccess: () => {
      setConfirmTgLogout(false);
      onOpenChange(false);
      queryClient.invalidateQueries({ queryKey: TG_STATUS_KEY });
    },
  });

  const appLock = useMutation({
    mutationFn: () => api.logout(),
    onSuccess: () => {
      onOpenChange(false);
      queryClient.invalidateQueries({ queryKey: TG_STATUS_KEY });
    },
  });

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-h-[calc(100dvh-2rem)] overflow-y-auto sm:max-w-md">
        <DialogHeader>
          <DialogTitle>{t('settings:title')}</DialogTitle>
          <DialogDescription>{t('settings:description')}</DialogDescription>
        </DialogHeader>

        <div className="space-y-2.5">
          <SectionLabel>{sourceLabel('telegram')}</SectionLabel>
          <div className="flex items-center gap-2 text-sm">
            <Phone className="size-4 text-muted-foreground" />
            <span>{tgConnected ? (status?.phone ?? t('settings:telegram.connected')) : t('settings:telegram.notConnected')}</span>
          </div>
          {/* Reachable only on a multi-source install: the gate no longer walls
              those off, so this is the one entry left to the Telegram login. */}
          {tgConnected ? (
            <Button
              variant="outline"
              size="sm"
              className="w-full justify-start text-destructive hover:text-destructive"
              onClick={() => setConfirmTgLogout(true)}
            >
              <LogOut className="size-4" />
              {t('settings:telegram.disconnect')}
            </Button>
          ) : (
            <Button variant="outline" size="sm" className="w-full justify-start" asChild>
              <Link to="/connect-telegram" onClick={() => onOpenChange(false)}>
                <LogIn className="size-4" />
                {t('settings:telegram.connect')}
              </Link>
            </Button>
          )}
        </div>

        <div className="space-y-2">
          <SectionLabel>{t('settings:appearance.title')}</SectionLabel>
          <div className="grid grid-cols-3 gap-1.5">
            {THEME_OPTIONS.map((opt) => (
              <SegmentedOption
                key={opt.value}
                icon={opt.icon}
                label={t(opt.labelKey)}
                active={theme === opt.value}
                onClick={() => setTheme(opt.value)}
              />
            ))}
          </div>
        </div>

        <div className="space-y-2">
          <SectionLabel>{t('settings:unreadMarker.title')}</SectionLabel>
          <div className="grid grid-cols-2 gap-1.5">
            {UNREAD_OPTIONS.map((opt) => (
              <SegmentedOption
                key={opt.value}
                icon={opt.icon}
                label={t(opt.labelKey)}
                active={unreadMode === opt.value}
                onClick={() => setUnreadMode(opt.value)}
              />
            ))}
          </div>
        </div>

        {OPEN_LANGUAGES.length > 1 && <LanguageSettings />}

        <div className="space-y-2">
          <SectionLabel>{t('settings:tweetLanguage.title')}</SectionLabel>
          <div className="grid grid-cols-2 gap-1.5 sm:grid-cols-4">
            {TWEET_LANGUAGES.map((code) => (
              <LanguageOption
                key={code}
                label={t(`languageName.${code}`)}
                selected={languages.includes(code)}
                onToggle={() => toggleLanguage(code)}
              />
            ))}
          </div>
          <p className="text-xs text-muted-foreground">{t('settings:tweetLanguage.hint')}</p>
        </div>

        <div className="space-y-2">
          <SectionLabel>{t('settings:forwardChannel.title')}</SectionLabel>
          <form
            className="flex gap-2"
            onSubmit={(e) => {
              e.preventDefault();
              setForward.mutate(forwardChannel.trim(), {
                onSuccess: () => toast.success(t('settings:forwardChannel.saved')),
              });
            }}
          >
            <Input
              value={forwardChannel}
              onChange={(e) => setForwardChannel(e.target.value)}
              placeholder={t('settings:forwardChannel.placeholder')}
            />
            <Button type="submit" variant="outline" disabled={!forwardDirty || setForward.isPending}>
              {t('save')}
            </Button>
          </form>
          <p className="text-xs text-muted-foreground">{t('settings:forwardChannel.hint')}</p>
        </div>

        <div className="space-y-2">
          <SectionLabel>{VIBE_READER_NAME}</SectionLabel>
          {/* The switch mirrors the extension's own; flipping it only *asks* (the
              answer comes back as vibe-reader:link), so no optimistic state here.
              Disabled without a bridge: there is nobody to ask. */}
          <div className="flex items-center gap-2 text-sm">
            <Puzzle className="size-4 text-muted-foreground" />
            <span className="flex-1">{vibeReaderStatusText(vibe)}</span>
            <Switch
              aria-label={t('settings:vibeReader.switchLabel')}
              checked={vibe.linked}
              disabled={!vibe.available}
              onCheckedChange={(v) => vibe.setLink(v)}
            />
          </div>
          <p className="text-xs text-muted-foreground">{t('settings:vibeReader.hint')}</p>
        </div>

        <div className="space-y-2">
          <SectionLabel>{t('settings:devices.title')}</SectionLabel>
          <DeviceList />
        </div>

        <Button
          variant="ghost"
          size="sm"
          className="w-full justify-start text-muted-foreground"
          onClick={() => appLock.mutate()}
        >
          <Lock className="size-4" />
          {t('settings:lockApp')}
        </Button>

        <ConfirmDialog
          open={confirmTgLogout}
          onOpenChange={setConfirmTgLogout}
          title={t('settings:telegram.disconnectTitle')}
          description={t('settings:telegram.disconnectDescription')}
          destructive
          confirmLabel={t('settings:telegram.disconnectConfirm')}
          pending={tgLogout.isPending}
          onConfirm={() => tgLogout.mutate()}
        />
      </DialogContent>
    </Dialog>
  );
}
