import type { ReactElement, ReactNode } from 'react';
import { Platform } from 'react-native';
import { SafeAreaProvider } from 'react-native-safe-area-context';

type ScreenLayoutProps = {
  options: { presentation?: string; sheetAllowedDetents?: unknown; headerShown?: boolean };
  children: ReactNode;
};

const isSheet = (presentation?: string): boolean => {
  if (presentation === 'formSheet') return true;
  if (Platform.OS !== 'ios') return false;
  return presentation === 'modal' || presentation === 'pageSheet';
};

/**
 * A sheet doesn't cover the window, so `useSafeAreaInsets()` and
 * `useSafeAreaFrame()` inside it must read the sheet's own metrics, not the window's.
 *
 * A screen pushed while a sheet is open is shown inside that sheet, which this
 * layout can't see, so headerless screens get their own provider too. Screens
 * with a header are left alone: under a translucent header, a nested provider
 * would count the header's height into the top inset.
 */
export const sheetSafeAreaLayout = ({ options, children }: ScreenLayoutProps): ReactElement => {
  if (!isSheet(options.presentation) && options.headerShown !== false) return <>{children}</>;
  // The provider defaults to flex: 1, which would stop the sheet from sizing to its content.
  const fitsContent = options.sheetAllowedDetents === 'fitToContents';
  return (
    <SafeAreaProvider style={fitsContent ? { flex: 0 } : undefined}>{children}</SafeAreaProvider>
  );
};
