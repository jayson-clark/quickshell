qt_add_library(quickshell-service-pam STATIC
	qml.cpp
	conversation.cpp
	ipc.cpp
	subprocess.cpp
)

qt_add_qml_module(quickshell-service-pam
	URI Quickshell.Services.Pam
	VERSION 0.1
	DEPENDENCIES QtQml
)

install_qml_module(quickshell-service-pam)

target_link_libraries(quickshell-service-pam PRIVATE
	Qt::Qml
	Qt::Quick # pch
)

if (APPLE)
	target_sources(quickshell-service-pam PRIVATE openpam/libpam.cpp)
	target_include_directories(quickshell-service-pam PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/openpam)
	# main.cpp includes subprocess.hpp for the macOS pam helper.
	target_include_directories(quickshell PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/openpam)
else()
	target_link_libraries(quickshell-service-pam PRIVATE pam ${PAM_LIBRARIES})
endif()

qs_module_pch(quickshell-service-pam)

target_link_libraries(quickshell PRIVATE quickshell-service-pamplugin)
