qt_add_library(quickshell-network STATIC
	network.cpp
	device.cpp
	wired.cpp
	wifi.cpp
	enums.cpp
	qml.cpp
)

target_include_directories(quickshell-network PRIVATE 
	${CMAKE_CURRENT_BINARY_DIR}
)

qt_add_qml_module(quickshell-network
	URI Quickshell.Networking
	VERSION 0.1
	DEPENDENCIES QtQml
)

qs_add_module_deps_light(quickshell-network quickshell-core)
install_qml_module(quickshell-network)
target_link_libraries(quickshell PRIVATE quickshell-networkplugin)

if (APPLE)
	target_sources(quickshell-network PRIVATE macos/backend.mm)
	set_source_files_properties(macos/backend.mm PROPERTIES
		COMPILE_OPTIONS "-fobjc-arc"
		SKIP_PRECOMPILE_HEADERS ON
	)
	target_link_libraries(quickshell-network PRIVATE Qt::Qml
		"-framework CoreWLAN"
		"-framework Network"
		"-framework SystemConfiguration"
		"-framework Foundation"
	)
	qs_module_pch(quickshell-network)
else()
	add_subdirectory(nm)
	target_compile_definitions(quickshell-network PRIVATE QS_NETWORK_NM)
	target_compile_definitions(quickshell-network-nm PRIVATE QS_NETWORK_NM)
	target_link_libraries(quickshell-network PRIVATE quickshell-network-nm Qt::Qml Qt::DBus)
	qs_add_link_dependencies(quickshell-network quickshell-dbus)
	qs_module_pch(quickshell-network SET dbus)
endif()
