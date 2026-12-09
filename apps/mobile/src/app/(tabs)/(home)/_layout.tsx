import { useTheme } from '../../../providers/ThemeProvider';
import { Stack } from 'expo-router';
import { useMemo } from 'react';
import { SafeAreaInsetsContext, useSafeAreaInsets } from 'react-native-safe-area-context';
import { isAndroid } from '../../../platform/detection';

const AppLayout = ({ segment }: { segment: string }) => {
  const { defaultScreenOptions } = useTheme();
  const insets = useSafeAreaInsets();
  const tabScreenInsets = useMemo(() => ({ ...insets, bottom: 0 }), [insets]);

  const initialRouteName = useMemo(() => {
    switch (segment) {
      default:
        return 'index';
    }
  }, [segment]);

  const stack = (
    <Stack initialRouteName={initialRouteName} screenOptions={defaultScreenOptions}>
      <Stack.Screen
        name="index"
        options={{
          // Hidden for now - `HomeMap` reserves its own top space from
          // `insets.top` directly instead of a header bar. Revisit once
          // this screen has a real header to show.
          headerShown: false,
        }}
      />
    </Stack>
  );
  // Same doubled bottom inset as in `(settings,protest-mode)/_layout.tsx`.
  if (!isAndroid) return stack;
  return (
    <SafeAreaInsetsContext.Provider value={tabScreenInsets}>{stack}</SafeAreaInsetsContext.Provider>
  );
};

export default AppLayout;
