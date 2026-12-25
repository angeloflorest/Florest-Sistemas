// Paleta reaproveitada dos tokens visuais do Florest ERP (index.html --florest-*), para manter a
// mesma identidade entre o ERP web e o app do garçom. Não altera nada do ERP — é só uma cópia dos
// valores de cor para uso no React Native (RN não lê CSS custom properties).
export const colors = {
  navy: "#004927",
  navyDark: "#02210e",
  blue: "#00703d",
  blueLight: "#e0f6e6",
  yellow: "#97f3ac",
  yellowHover: "#71e994",
  bg: "#f4f8f5",
  surface: "#FFFFFF",
  border: "#dde7e0",
  text: "#02210e",
  muted: "#52655b",
  success: "#1E9450",
  successSoft: "#E4F5EA",
  danger: "#D64545",
  dangerSoft: "#FBE7E5",
  warning: "#F0A825",
  warningSoft: "#FDF0DC",
  white: "#FFFFFF",
};

export const spacing = {
  xs: 4,
  sm: 8,
  md: 12,
  lg: 16,
  xl: 24,
  xxl: 32,
};

export const radius = {
  sm: 8,
  md: 12,
  lg: 16,
  xl: 20,
  pill: 999,
};

export const typography = {
  h1: { fontSize: 26, fontWeight: "700" as const, color: colors.navy },
  h2: { fontSize: 20, fontWeight: "700" as const, color: colors.navy },
  h3: { fontSize: 16, fontWeight: "600" as const, color: colors.text },
  body: { fontSize: 15, fontWeight: "400" as const, color: colors.text },
  muted: { fontSize: 13, fontWeight: "400" as const, color: colors.muted },
  button: { fontSize: 16, fontWeight: "700" as const, color: colors.navy },
};
