import { createContext, use, useCallback, useEffect, useRef, useState } from 'react';
import * as Notifications from 'expo-notifications';
import { AndroidImportance } from 'expo-notifications';
import { useAuth } from './AuthProvider';
import { usePermissions } from './PermissionsProvider';
import { Platform } from 'react-native';
import * as Device from 'expo-device';
import { useRouter } from 'expo-router';
import { useQueryClient } from '@tanstack/react-query';
import { useToast } from '../components/Toast';
import {
  userDevicesOptions,
  mePendingActionsOptions,
  userRecoveryRequestCurrentOptions,
  userTrustedContactsOptions,
  useMePushTokenSetMutation,
  userKeys,
} from '@libs/query-client';
import { useTranslations } from 'use-intl';
import type { PushContent } from '@libs/api-js';
import type { PermissionStatus } from '../lib/permissions/types';

type NotificationsContextType = {
  permissionStatus: PermissionStatus;
  pushToken: string | null;
  notifications: Notifications.Notification[] | null;
  error?: Error | null;
};

const NotificationsContext = createContext<NotificationsContextType | undefined>(undefined);

export const useNotifications = () => {
  const ctx = use(NotificationsContext);
  if (!ctx) throw new Error('useNotifications must be used in NotificationsProvider');
  return ctx;
};

export const NotificationsProvider = ({ children }: { children: React.ReactNode }) => {
  const toast = useToast();
  const t = useTranslations();
  const router = useRouter();
  const queryClient = useQueryClient();
  const { user, pushToken, setPushToken } = useAuth();
  const userId = user?.id;
  const notificationsPermission = usePermissions().notifications;
  const [notifications, setNotifications] = useState<Notifications.Notification[] | null>(null);
  const [error, setError] = useState<Error | null>(null);

  const notificationsListener = useRef<Notifications.EventSubscription | null>(null);
  const responseListener = useRef<Notifications.EventSubscription | null>(null);

  const { mutate: updatePushToken } = useMePushTokenSetMutation();

  const handleRegisterForPushNotificationsAsync = useCallback(async () => {
    if (Platform.OS === 'android') {
      await Notifications.setNotificationChannelAsync('default', {
        name: 'default',
        importance: AndroidImportance.MAX,
        vibrationPattern: [0, 250, 250, 250],
        lightColor: '#FF231F7C',
      });
    }

    if (Device.isDevice) {
      // `request()` is safe to call even when already granted/denied -
      // it just returns the cached OS decision instead of re-prompting
      // (see `PermissionsProvider`).
      const granted = await notificationsPermission.request();
      if (!granted) {
        throw new Error('Permission not granted to get push token for push notification!');
      }
      try {
        // Raw native token (FCM registration token on Android, APNs device
        // token on iOS) - sent straight to our own API/notify, not through
        // Expo's push service (throttled, and we already run FCM/APNs
        // credentials elsewhere), so no EAS project id needed here.
        const pushTokenString = (await Notifications.getDevicePushTokenAsync()).data;
        return pushTokenString;
      } catch (e) {
        throw new Error(`${e}`);
      }
    } else {
      throw new Error('Must use physical device for push notifications');
    }
  }, [notificationsPermission]);

  /**
   * Keeps the react-query cache honest the moment a push actually tells us
   * something changed server-side - same events `useUserEventsSocket`
   * reacts to live over the websocket, but that's only connected while the
   * app is foregrounded. A push is the only signal left once it isn't (or
   * once a query that matters, e.g. `recoveryRequestCurrentOptions` on
   * `settings/recovery`, isn't even mounted to pick up a focus refetch) -
   * without this, e.g. `recovery-request:ready` would leave the "recovery
   * in progress" screen stuck showing stale data until something else
   * happened to refetch it. Runs on *every* receipt (foreground or not),
   * not just a tap - `data.kind` is the only thing read here, so this
   * never needs updating when a new field is added to a variant, only
   * when a whole new kind is.
   */
  const invalidateForNotification = useCallback(
    (data: PushContent) => {
      switch (data.kind) {
        case 'trusted-contact-accepted':
          queryClient.invalidateQueries({
            queryKey: userTrustedContactsOptions({ userId }).queryKey,
          });
          break;
        case 'recovery-request-created':
          queryClient.invalidateQueries({ queryKey: mePendingActionsOptions().queryKey });
          break;
        case 'recovery-request-contact-responded':
        case 'recovery-request-ready':
        case 'recovery-request-failed':
          queryClient.invalidateQueries({
            queryKey: userRecoveryRequestCurrentOptions({ userId }).queryKey,
          });
          break;
        case 'device-approval-requested':
          queryClient.invalidateQueries({ queryKey: mePendingActionsOptions().queryKey });
          queryClient.invalidateQueries({ queryKey: userDevicesOptions({ userId }).queryKey });
          break;
        // Somebody is asking to read this account's recordings. The owner's
        // window to refuse is bounded, so this has to land on screen even if
        // the app was closed when the request was made.
        case 'data-access-requested':
          queryClient.invalidateQueries({
            queryKey: userKeys.dataAccessRequestCurrent({ userId: userId ?? '' }),
          });
          queryClient.invalidateQueries({ queryKey: mePendingActionsOptions().queryKey });
          break;
        case 'device-approved':
        case 'device-declined':
          queryClient.invalidateQueries({ queryKey: mePendingActionsOptions().queryKey });
          queryClient.invalidateQueries({ queryKey: userDevicesOptions({ userId }).queryKey });
          queryClient.invalidateQueries({
            queryKey: userRecoveryRequestCurrentOptions({ userId }).queryKey,
          });
          break;
        default:
          data satisfies never;
      }
    },
    [queryClient],
  );

  /** Where tapping the notification (or its in-app toast) actually takes
   * you - the screen that already shows whatever just changed, picked
   * fresh by `invalidateForNotification` above by the time this runs. */
  const handleRedirect = useCallback(
    (data: PushContent) => {
      switch (data.kind) {
        case 'trusted-contact-accepted':
          router.push('/settings/trusted-contacts');
          break;
        case 'recovery-request-created':
          router.push('/settings/trusted-contacts/as-contact');
          break;
        case 'recovery-request-contact-responded':
        case 'recovery-request-ready':
        case 'recovery-request-failed':
        case 'device-approved':
        case 'device-declined':
          router.push('/settings/recovery');
          break;
        case 'device-approval-requested':
          router.push('/settings/devices');
          break;
        // No request id in the payload, so no deep link to the `as-owner`
        // sheet - it isn't needed: the invalidation above refreshes the
        // pending-actions feed and the gate pops that sheet over this screen.
        case 'data-access-requested':
          router.push('/settings/recovery');
          break;
        default:
          data satisfies never;
      }
    },
    [router],
  );

  const handleResponse = useCallback(
    (response: Notifications.NotificationResponse) => {
      // iOS APNs : data in response.notification.request.trigger.payload.data
      // Android FCM : data in response.notification.request.content.data
      const data = (response.notification.request.content.data ||
        (response.notification.request.trigger as any).payload.data) as PushContent | undefined;
      if (data) {
        invalidateForNotification(data);
        handleRedirect(data);
      }
    },
    [invalidateForNotification, handleRedirect],
  );

  const handleToast = useCallback(
    (notification: Notifications.Notification) => {
      const data = (notification.request.content.data ||
        (notification.request.trigger as any).payload.data) as PushContent | undefined;
      if (data) invalidateForNotification(data);
      toast.info(
        notification.request.content.title || t('messages.new_notification', { count: 1 }),
        {
          description: notification.request.content.body ?? undefined,
          onPress: data ? () => handleRedirect(data) : undefined,
        },
      );
    },
    [toast, t, invalidateForNotification, handleRedirect],
  );

  useEffect(() => {
    if (!user) return;

    // Register token — async registration, state updates happen in the resolved callback.
    handleRegisterForPushNotificationsAsync().then(
      (token) => {
        setPushToken(token);
        updatePushToken({
          provider: Platform.OS === 'ios' ? 'apns' : 'fcm',
          token,
          deviceType: Platform.OS === 'ios' ? 'ios' : 'android',
        });
      },
      (err) => {
        console.error('Error getting push token:', err);
        setError(err);
      },
    );

    // Listener when app is open
    notificationsListener.current = Notifications.addNotificationReceivedListener(
      (notification) => {
        console.log('🔔 Notification received:', notification);
        setNotifications((prev) => (prev ? [...prev, notification] : [notification]));
        handleToast(notification);
      },
    );

    // Listener when notification is clicked
    responseListener.current = Notifications.addNotificationResponseReceivedListener((response) => {
      console.log('🔔 Notification response received:', JSON.stringify(response, null, 2));
      handleResponse(response);
    });

    // Handle notification that opened the app
    (async () => {
      const initialResponse = Notifications.getLastNotificationResponse();
      if (initialResponse) {
        console.log('🔔 Initial notification response:', JSON.stringify(initialResponse, null, 2));
        handleResponse(initialResponse);
        await Notifications.clearLastNotificationResponseAsync();
      }
    })();

    return () => {
      notificationsListener.current?.remove();
      responseListener.current?.remove();
    };
  }, [
    user,
    handleRegisterForPushNotificationsAsync,
    setPushToken,
    updatePushToken,
    handleToast,
    handleResponse,
  ]);

  return (
    <NotificationsContext.Provider
      value={{
        permissionStatus: notificationsPermission.status,
        pushToken,
        notifications,
        error,
      }}
    >
      {children}
    </NotificationsContext.Provider>
  );
};
