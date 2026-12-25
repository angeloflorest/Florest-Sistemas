import { Redirect, router } from "expo-router";
import { View } from "react-native";
import { PrimaryButton } from "../../components/PrimaryButton";
import { useAuth } from "../../context/AuthContext";
import { colors, spacing } from "../../lib/theme";
import { temAcessoAoBar, temAcessoAGastronomia } from "../../services/auth";

export default function Modulos() {
  const { perfil } = useAuth();
  const bar = temAcessoAoBar(perfil);
  const gastronomia = temAcessoAGastronomia(perfil);
  if (!bar && !gastronomia) return <Redirect href="/login" />;
  if (!gastronomia) return <Redirect href="/(app)/mesas" />;
  if (!bar) return <Redirect href="/(app)/gastronomia" />;

  return (
    <View style={{ flex: 1, backgroundColor: colors.bg, padding: spacing.xl, gap: spacing.md }}>
      <PrimaryButton titulo="Bar" onPress={() => router.push("/(app)/mesas")} />
      <PrimaryButton titulo="Gastronomia" onPress={() => router.push("/(app)/gastronomia")} />
    </View>
  );
}
