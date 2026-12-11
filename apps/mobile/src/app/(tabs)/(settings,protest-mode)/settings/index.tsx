import { useCallback, useRef } from 'react';
import { Alert, Linking, Platform } from 'react-native';
import { useRouter } from 'expo-router';
import { useQuery } from '@tanstack/react-query';
import * as Application from 'expo-application';
import Constants from 'expo-constants';
import * as Updates from 'expo-updates';
import { Host, Icon, Row, FieldGroup, RNHostView, Spacer, Text as NativeText } from '@expo/ui';
import {
  background,
  buttonStyle,
  controlSize,
  frame,
  listRowBackground,
  scrollContentBackground,
  tint,
} from '@expo/ui/swift-ui/modifiers';
import { fillMaxWidth } from '@expo/ui/jetpack-compose/modifiers';
import { useFormatter, useTranslations } from 'use-intl';
import { useTheme } from '../../../../providers/ThemeProvider';
import { useAuth } from '../../../../providers/AuthProvider';
import { useSync } from '../../../../providers/sync';
import { useUIStore } from '../../../../stores/useUIStore';
import { View } from '../../../../components/ui/view';
import { Avatar } from '../../../../components/ui/Avatar';
import { NativeButton } from '../../../../components/ui/NativeButton';
import { Icons } from '../../../../constants/icons';
import app from '../../../../constants/app';
import { MOBILE_APP_STORE_URL, systemStatusQueryOptions } from '../../../../lib/api/app-version';

const DEBUG_TAP_WINDOW_MS = 600;
const DEBUG_TAP_COUNT = 3;

// An OTA update replaces the JS, not the binary: the version it was released as comes with
// its config, while nativeApplicationVersion stays the store build's.
const nativeVersion = Application.nativeApplicationVersion;
const appVersion = Constants.expoConfig?.version ?? nativeVersion;
const runningUpdate =
  Updates.isEnabled && !Updates.isEmbeddedLaunch && Updates.updateId
    ? { id: Updates.updateId.slice(0, 7), createdAt: Updates.createdAt }
    : null;

const SettingsScreen = () => {
  const router = useRouter();
  const t = useTranslations();
  const format = useFormatter();
  const { user, logout } = useAuth();
  const { colors, theme, mode, isLiquidGlassAvailable } = useTheme();
  const { totalPendingCount: pendingSyncCount } = useSync();
  const debug = useUIStore((state) => state.debug);
  const toggleDebug = useUIStore((state) => state.toggleDebug);
  const { data: status } = useQuery(systemStatusQueryOptions());
  const storeUrl = status && status.version.status !== 'up_to_date' ? MOBILE_APP_STORE_URL : null;

  const versionLabel = [
    `${app.name} • v${appVersion || 'N/A'}`,
    runningUpdate &&
      [
        nativeVersion,
        `OTA ${runningUpdate.id}`,
        runningUpdate.createdAt &&
          format.dateTime(runningUpdate.createdAt, { dateStyle: 'medium' }),
      ]
        .filter(Boolean)
        .join(' · '),
  ]
    .filter(Boolean)
    .join('\n');

  const versionTapCountRef = useRef(0);
  const versionTapTimerRef = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);

  const handleVersionTap = useCallback(() => {
    clearTimeout(versionTapTimerRef.current);
    versionTapCountRef.current += 1;

    if (versionTapCountRef.current >= DEBUG_TAP_COUNT) {
      versionTapCountRef.current = 0;
      const willEnable = !debug;
      toggleDebug();
      Alert.alert(
        t(willEnable ? 'messages.debug_mode_enabled' : 'messages.debug_mode_disabled'),
        undefined,
        undefined,
        { userInterfaceStyle: mode },
      );
      return;
    }

    versionTapTimerRef.current = setTimeout(() => {
      versionTapCountRef.current = 0;
    }, DEBUG_TAP_WINDOW_MS);
  }, [debug, toggleDebug, t, mode]);

  const handleSignIn = useCallback(() => {
    router.push('/auth');
  }, [router]);

  const handleAppearance = useCallback(() => {
    router.push('/settings/appearance');
  }, [router]);

  const handleAccount = useCallback(() => {
    router.push('/settings/account');
  }, [router]);

  const handleTrustedContacts = useCallback(() => {
    router.push('/settings/trusted-contacts');
  }, [router]);

  const handleDevices = useCallback(() => {
    router.push('/settings/devices');
  }, [router]);

  const handleRecovery = useCallback(() => {
    router.push('/settings/recovery');
  }, [router]);

  const handleDebug = useCallback(() => {
    router.push('/settings/debug');
  }, [router]);

  const handlePermissions = useCallback(() => {
    router.push('/settings/permissions');
  }, [router]);

  const handleMeshRelay = useCallback(() => {
    router.push('/settings/mesh-relay');
  }, [router]);

  const handleProtestMode = useCallback(() => {
    router.push('/settings/protest-mode');
  }, [router]);

  const handleSignOut = useCallback(() => {
    // Reports and offline-first `/me` field edits are the only things
    // this abandons (see `AuthProvider`'s `logout`) - the recovery-key
    // tasks only ever pull from the server, so they never contribute to
    // this count and never need this warning.
    const [title, message] =
      pendingSyncCount > 0
        ? [
            t('pages.settings.sign_out_pending_title'),
            t('pages.settings.sign_out_pending_message', { count: pendingSyncCount }),
          ]
        : [t('messages.are_u_sure'), undefined];

    Alert.alert(
      title,
      message,
      [
        { text: t('messages.cancel'), style: 'cancel' },
        { text: t('messages.sign_out'), style: 'destructive', onPress: logout },
      ],
      { userInterfaceStyle: mode },
    );
  }, [t, logout, mode, pendingSyncCount]);

  const signInIosModifiers = [
    buttonStyle(isLiquidGlassAvailable ? 'glassProminent' : 'borderedProminent'),
    controlSize('extraLarge'),
    tint(colors.secondary),
    listRowBackground(colors.muted),
  ];

  const updateIosModifiers = [
    buttonStyle(isLiquidGlassAvailable ? 'glassProminent' : 'borderedProminent'),
    controlSize('extraLarge'),
    tint(colors.primary),
    listRowBackground(colors.muted),
  ];

  const signInLabelModifiers =
    Platform.OS === 'ios' ? [frame({ maxWidth: Infinity })] : [fillMaxWidth()];

  return (
    <View style={{ flex: 1, backgroundColor: colors.background }}>
      <Host
        style={{ flex: 1, width: '100%' }}
        seedColor={colors.foreground}
        // Without this, Compose derives light/dark from the device setting
        // (`isSystemInDarkTheme()`), so a theme forced in-app renders the
        // Material palette of the opposite scheme.
        colorScheme={mode}
      >
        <FieldGroup
          style={{ backgroundColor: colors.background }}
          modifiers={
            Platform.OS === 'ios'
              ? [
                  scrollContentBackground('hidden'),
                  background(colors.background),
                  tint(colors.foreground),
                ]
              : undefined
          }
        >
          {storeUrl && (
            <FieldGroup.Section>
              <NativeButton
                onPress={() => Linking.openURL(storeUrl)}
                style={{ paddingVertical: theme.spaces.sm }}
                colors={{
                  containerColor: colors.primary,
                  contentColor: colors.primaryForeground,
                }}
                iosModifiers={updateIosModifiers}
                androidModifiers={[fillMaxWidth()]}
                androidContentPadding={{ top: theme.spaces.sm, bottom: theme.spaces.sm }}
              >
                <NativeText
                  textStyle={{ color: colors.primaryForeground, textAlign: 'center' }}
                  modifiers={signInLabelModifiers}
                >
                  {t('messages.update_now')}
                </NativeText>
              </NativeButton>
            </FieldGroup.Section>
          )}

          <FieldGroup.Section>
            {!user ? (
              <NativeButton
                onPress={handleSignIn}
                style={{ paddingVertical: theme.spaces.sm }}
                colors={{
                  containerColor: colors.secondary,
                  contentColor: colors.secondaryForeground,
                }}
                iosModifiers={signInIosModifiers}
                androidModifiers={[fillMaxWidth()]}
                androidContentPadding={{ top: theme.spaces.sm, bottom: theme.spaces.sm }}
              >
                <NativeText
                  textStyle={{ color: colors.secondaryForeground, textAlign: 'center' }}
                  modifiers={signInLabelModifiers}
                >
                  {t('messages.sign_in')}
                </NativeText>
              </NativeButton>
            ) : (
              <>
                <Row
                  spacing={theme.spaces.md}
                  alignment="center"
                  modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
                >
                  {/* `RNHostView` defaults to `matchContents: false`, which
                      sizes a hosted RN view to its *parent* - the avatar then
                      ate the whole row and pushed the name to the trailing
                      edge. */}
                  <RNHostView matchContents>
                    <Avatar uri={user.image} size={theme.spaces['4xl']} />
                  </RNHostView>
                  <NativeText textStyle={{ color: colors.foreground }}>
                    {user.username ? `@${user.username}` : user.name || user.email || ''}
                  </NativeText>
                  <Spacer flexible />
                </Row>
                <Row
                  spacing={theme.spaces.md}
                  alignment="center"
                  onPress={handleAccount}
                  modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
                >
                  <Icon name={Icons.user} size={theme.icons.sizes.md} color={colors.foreground} />
                  <NativeText textStyle={{ color: colors.foreground }}>
                    {t('messages.account')}
                  </NativeText>
                  <Spacer flexible />
                  <Icon
                    name={Icons.chevronRight}
                    size={theme.icons.sizes.sm}
                    color={colors.mutedForeground}
                  />
                </Row>
                <Row
                  spacing={theme.spaces.md}
                  alignment="center"
                  onPress={handleTrustedContacts}
                  modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
                >
                  <Icon name={Icons.people} size={theme.icons.sizes.md} color={colors.foreground} />
                  <NativeText textStyle={{ color: colors.foreground }}>
                    {t('messages.trusted_contacts')}
                  </NativeText>
                  <Spacer flexible />
                  <Icon
                    name={Icons.chevronRight}
                    size={theme.icons.sizes.sm}
                    color={colors.mutedForeground}
                  />
                </Row>
                <Row
                  spacing={theme.spaces.md}
                  alignment="center"
                  onPress={handleDevices}
                  modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
                >
                  <Icon name={Icons.device} size={theme.icons.sizes.md} color={colors.foreground} />
                  <NativeText textStyle={{ color: colors.foreground }}>
                    {t('messages.devices')}
                  </NativeText>
                  <Spacer flexible />
                  <Icon
                    name={Icons.chevronRight}
                    size={theme.icons.sizes.sm}
                    color={colors.mutedForeground}
                  />
                </Row>
                <Row
                  spacing={theme.spaces.md}
                  alignment="center"
                  onPress={handleRecovery}
                  modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
                >
                  <Icon name={Icons.lock} size={theme.icons.sizes.md} color={colors.foreground} />
                  <NativeText textStyle={{ color: colors.foreground }}>
                    {t('messages.recovery')}
                  </NativeText>
                  <Spacer flexible />
                  <Icon
                    name={Icons.chevronRight}
                    size={theme.icons.sizes.sm}
                    color={colors.mutedForeground}
                  />
                </Row>
                <Row
                  spacing={theme.spaces.md}
                  alignment="center"
                  onPress={handleSignOut}
                  modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
                >
                  <Icon
                    name={Icons.signOut}
                    size={theme.icons.sizes.md}
                    color={colors.destructive}
                  />
                  <NativeText textStyle={{ color: colors.destructive }}>
                    {t('messages.sign_out')}
                  </NativeText>
                </Row>
              </>
            )}
          </FieldGroup.Section>

          <FieldGroup.Section>
            <Row
              spacing={theme.spaces.md}
              alignment="center"
              onPress={handleAppearance}
              modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
            >
              <Icon name={Icons.appearance} size={theme.icons.sizes.md} color={colors.foreground} />
              <NativeText textStyle={{ color: colors.foreground }}>
                {t('messages.appearance')}
              </NativeText>
              <Spacer flexible />
              <Icon
                name={Icons.chevronRight}
                size={theme.icons.sizes.sm}
                color={colors.mutedForeground}
              />
            </Row>
            <Row
              spacing={theme.spaces.md}
              alignment="center"
              onPress={handlePermissions}
              modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
            >
              <Icon name={Icons.shield} size={theme.icons.sizes.md} color={colors.foreground} />
              <NativeText textStyle={{ color: colors.foreground }}>
                {t('messages.permissions')}
              </NativeText>
              <Spacer flexible />
              <Icon
                name={Icons.chevronRight}
                size={theme.icons.sizes.sm}
                color={colors.mutedForeground}
              />
            </Row>
            <Row
              spacing={theme.spaces.md}
              alignment="center"
              onPress={handleMeshRelay}
              modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
            >
              <Icon name={Icons.bluetooth} size={theme.icons.sizes.md} color={colors.foreground} />
              <NativeText textStyle={{ color: colors.foreground }}>
                {t('messages.mesh_relay')}
              </NativeText>
              <Spacer flexible />
              <Icon
                name={Icons.chevronRight}
                size={theme.icons.sizes.sm}
                color={colors.mutedForeground}
              />
            </Row>
            <Row
              spacing={theme.spaces.md}
              alignment="center"
              onPress={handleProtestMode}
              modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
            >
              <Icon name={Icons.megaphone} size={theme.icons.sizes.md} color={colors.foreground} />
              <NativeText textStyle={{ color: colors.foreground }}>
                {t('pages.settings.protest_mode.title')}
              </NativeText>
              <Spacer flexible />
              <Icon
                name={Icons.chevronRight}
                size={theme.icons.sizes.sm}
                color={colors.mutedForeground}
              />
            </Row>
            {debug && (
              <Row
                spacing={theme.spaces.md}
                alignment="center"
                onPress={handleDebug}
                modifiers={Platform.OS === 'ios' ? [listRowBackground(colors.muted)] : undefined}
              >
                <Icon name={Icons.settings} size={theme.icons.sizes.md} color={colors.foreground} />
                <NativeText textStyle={{ color: colors.foreground }}>Debug</NativeText>
                <Spacer flexible />
                <Icon
                  name={Icons.chevronRight}
                  size={theme.icons.sizes.sm}
                  color={colors.mutedForeground}
                />
              </Row>
            )}

            <FieldGroup.SectionFooter>
              <NativeText
                onPress={handleVersionTap}
                textStyle={{ color: colors.mutedForeground, textAlign: 'center' }}
                modifiers={
                  Platform.OS === 'ios' ? [frame({ maxWidth: Infinity })] : [fillMaxWidth()]
                }
              >
                {versionLabel}
              </NativeText>
            </FieldGroup.SectionFooter>
          </FieldGroup.Section>
        </FieldGroup>
      </Host>
    </View>
  );
};

export default SettingsScreen;
