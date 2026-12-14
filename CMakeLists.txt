cmake_minimum_required(VERSION 3.21)
project(omawrite LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

# Widgets and PrintSupport are for the system print dialog, which is why the
# app runs a QApplication rather than a QGuiApplication.
find_package(Qt6 REQUIRED COMPONENTS
  Core Gui Concurrent Widgets PrintSupport Qml Quick QuickControls2 PdfQuick DBus Test GuiPrivate)
find_package(Qt6 QUIET COMPONENTS WebEngineQuick)

# Everything but main.cpp, shared by the app and the tests, so each source
# compiles once and a new file in src/ needs no line here.
file(GLOB omawrite_sources CONFIGURE_DEPENDS src/*.cpp src/*.h)
list(REMOVE_ITEM omawrite_sources ${CMAKE_SOURCE_DIR}/src/main.cpp)
add_library(omawrite_core STATIC ${omawrite_sources})
target_include_directories(omawrite_core PUBLIC src)
# md4c renders read mode; Qt itself links it, so it is already installed.
find_package(PkgConfig REQUIRED)
pkg_check_modules(MD4C_HTML REQUIRED IMPORTED_TARGET md4c-html)
target_link_libraries(omawrite_core PUBLIC
  PkgConfig::MD4C_HTML
  Qt6::Core Qt6::Gui Qt6::Concurrent Qt6::Widgets Qt6::PrintSupport
  Qt6::Qml Qt6::Quick Qt6::QuickControls2 Qt6::DBus)
target_compile_options(omawrite_core PUBLIC -Wall -Wextra)

add_executable(omawrite src/main.cpp src/resources.qrc)
target_link_libraries(omawrite PRIVATE omawrite_core)
if(Qt6WebEngineQuick_FOUND)
  target_link_libraries(omawrite PRIVATE Qt6::WebEngineQuick)
  target_compile_definitions(omawrite PRIVATE OMAWRITE_HAS_WEBENGINE=1)
endif()

# The tests read the QML they drive straight from src/.
enable_testing()
add_executable(omawrite_tests tests/omawrite_tests.cpp)
target_link_libraries(omawrite_tests PRIVATE omawrite_core Qt6::Test Qt6::GuiPrivate)
add_test(NAME omawrite_tests COMMAND omawrite_tests)
# An empty platform theme keeps tests independent of the host desktop theme.
set_tests_properties(omawrite_tests PROPERTIES
  ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QPA_PLATFORMTHEME=")

# This fork's vault features have their own suite, so upstream's stays as it is.
add_executable(vault_tests tests/vault_tests.cpp)
target_link_libraries(vault_tests PRIVATE omawrite_core Qt6::Test)
add_test(NAME vault_tests COMMAND vault_tests)
set_tests_properties(vault_tests PROPERTIES
  ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QPA_PLATFORMTHEME=")
