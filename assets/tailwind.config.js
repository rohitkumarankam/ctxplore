/** @type {import('tailwindcss').Config} */
module.exports = {
  content: ["./js/**/*.js", "../lib/*_web.ex", "../lib/*_web/**/*.*ex"],
  theme: {
    extend: {},
  },
  plugins: [],
  safelist: [
    // Ensure color classes are always included
    "bg-blue-100",
    "text-blue-600",
    "bg-green-100",
    "text-green-600",
    "bg-yellow-100",
    "text-yellow-600",
    "bg-red-100",
    "text-red-600",
    "bg-indigo-100",
    "text-indigo-600",
    "bg-amber-100",
    "text-amber-600",
    "bg-gray-100",
    "text-gray-600",
    // Status colors
    "bg-green-100",
    "text-green-800",
    "bg-red-100",
    "text-red-800",
    "bg-yellow-100",
    "text-yellow-800",
    "bg-gray-100",
    "text-gray-800",
  ],
};
