#-----------------------------------------------------------------------------
#
# OpenCASCADEConfig.cmake - OpenCASCADE CMake configuration file for external projects.
#
# This file is configured by OpenCASCADE.
#

# The OpenCASCADE version number
set (OpenCASCADE_MAJOR_VERSION       "8")
set (OpenCASCADE_MINOR_VERSION       "0")
set (OpenCASCADE_MAINTENANCE_VERSION "2")
set (OpenCASCADE_DEVELOPMENT_VERSION "")

if (TRUE)
  
####### Expanded from @PACKAGE_INIT@ by configure_package_config_file() #######
####### Any changes to this file will be overwritten by the next CMake run ####
####### The input file was OpenCASCADEConfig.cmake.in                            ########

get_filename_component(PACKAGE_PREFIX_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../" ABSOLUTE)

####################################################################################
  set (OpenCASCADE_INSTALL_PREFIX "${PACKAGE_PREFIX_DIR}")
  set (OpenCASCADE_BINARY_DIR   "${PACKAGE_PREFIX_DIR}/bin")
  set (OpenCASCADE_LIBRARY_DIR  "${PACKAGE_PREFIX_DIR}/lib")
  set (OpenCASCADE_SCRIPT_DIR   "${PACKAGE_PREFIX_DIR}/bin")
  set (OpenCASCADE_INCLUDE_DIR  "${PACKAGE_PREFIX_DIR}/include/opencascade")
  set (OpenCASCADE_RESOURCE_DIR "${PACKAGE_PREFIX_DIR}/share/opencascade/resources")
else()
  set (OpenCASCADE_INSTALL_PREFIX "/tmp/occt-build")
  set (OpenCASCADE_SCRIPT_DIR "/tmp/occt-build")
  set (OpenCASCADE_INCLUDE_DIR "/tmp/occt-build/include/opencascade")
  set (OpenCASCADE_RESOURCE_DIR "/tmp/occt-src/resources")
  string (TOUPPER "${CMAKE_BUILD_TYPE}" _occt_build_config)
  if (ON)
    set (OpenCASCADE_BINARY_DIR  "/tmp/occt-build/mac64/clang/bin")
    set (OpenCASCADE_LIBRARY_DIR "/tmp/occt-build/mac64/clang/lib")
  elseif (_occt_build_config STREQUAL "DEBUG")
    set (OpenCASCADE_BINARY_DIR  "/tmp/occt-build/mac64/clang/bind")
    set (OpenCASCADE_LIBRARY_DIR "/tmp/occt-build/mac64/clang/libd")
  elseif (_occt_build_config STREQUAL "RELWITHDEBINFO")
    set (OpenCASCADE_BINARY_DIR  "/tmp/occt-build/mac64/clang/bini")
    set (OpenCASCADE_LIBRARY_DIR "/tmp/occt-build/mac64/clang/libi")
  else()
    # Multi-config consumers select configuration-specific paths from imported targets.
    set (OpenCASCADE_BINARY_DIR  "/tmp/occt-build/mac64/clang/bin")
    set (OpenCASCADE_LIBRARY_DIR "/tmp/occt-build/mac64/clang/lib")
  endif()
endif()

# The C and C++ flags added by OpenCASCADE to the cmake-configured flags.
set (OpenCASCADE_C_FLAGS      "   -fexceptions   -fPIC   -Wno-elaborated-enum-base")
set (OpenCASCADE_CXX_FLAGS    "-stdlib=libc++  -fexceptions -fPIC -Wno-elaborated-enum-base -Wall -Wextra -Wshorten-64-to-32")
set (OpenCASCADE_LINKER_FLAGS   "-lm ")

# List of available OpenCASCADE modules.
set (OpenCASCADE_MODULES FoundationClasses;ModelingData;ModelingAlgorithms;Visualization;ApplicationFramework;DataExchange)

# List of available OpenCASCADE libraries for each module
set (OpenCASCADE_FoundationClasses_LIBRARIES TKernel;TKMath)
set (OpenCASCADE_ModelingData_LIBRARIES TKG2d;TKG3d;TKGeomBase;TKBRep)
set (OpenCASCADE_ModelingAlgorithms_LIBRARIES TKGeomAlgo;TKTopAlgo;TKPrim;TKBO;TKShHealing;TKBool;TKHLR;TKHelix;TKFillet;TKOffset;TKFeat;TKMesh;TKXMesh;TKExpress)
set (OpenCASCADE_ApplicationFramework_LIBRARIES TKCDF;TKLCAF;TKCAF;TKBinL;TKXmlL;TKBin;TKXml;TKStdL;TKStd;TKTObj;TKBinTObj;TKXmlTObj;TKVCAF)
set (OpenCASCADE_DataExchange_LIBRARIES TKDE;TKXSBase;TKDESTEP;TKXCAF;TKDEIGES;TKDESTL;TKDEVRML;TKRWMesh;TKDECascade;TKBinXCAF;TKXmlXCAF;TKDEOBJ;TKDEPLY)

# List of available OpenCASCADE libraries.
set (OpenCASCADE_LIBRARIES TKernel;TKMath;TKG2d;TKG3d;TKGeomBase;TKBRep;TKGeomAlgo;TKTopAlgo;TKPrim;TKBO;TKShHealing;TKBool;TKHLR;TKHelix;TKFillet;TKOffset;TKFeat;TKMesh;TKXMesh;TKExpress;TKCDF;TKLCAF;TKCAF;TKBinL;TKXmlL;TKBin;TKXml;TKStdL;TKStd;TKTObj;TKBinTObj;TKXmlTObj;TKVCAF;TKService;TKV3d;TKDE;TKXSBase;TKDESTEP;TKXCAF;TKDEIGES;TKDESTL;TKDEVRML;TKRWMesh;TKDECascade;TKBinXCAF;TKXmlXCAF;TKDEOBJ;TKDEPLY)

# OpenCASCADE global configuration options.
set (OpenCASCADE_COMPILER          "clang")
set (OpenCASCADE_BUILD_WITH_DEBUG  )
set (OpenCASCADE_BUILD_SHARED_LIBS ON)
set (OpenCASCADE_BUILD_TYPE        "Release")

# Use of third-party libraries.
set (OpenCASCADE_WITH_TCL       OFF)
set (OpenCASCADE_WITH_FREETYPE  OFF)
set (OpenCASCADE_WITH_FREEIMAGE OFF)
set (OpenCASCADE_WITH_TBB       OFF)
set (OpenCASCADE_WITH_VTK       )
set (OpenCASCADE_WITH_FFMPEG    OFF)
set (OpenCASCADE_WITH_GLES2     )

set (OpenCASCADE_WITH_GLX       OFF)

# Validate each request before importing targets or applying build flags.
set (OpenCASCADE_FOUND TRUE)
unset (OpenCASCADE_NOTFOUND_MESSAGE)
set (_occt_requested_modules)
if (OpenCASCADE_FIND_COMPONENTS)
  foreach (_occt_component IN LISTS OpenCASCADE_FIND_COMPONENTS)
    list (FIND OpenCASCADE_MODULES "${_occt_component}" _occt_component_index)
    if (_occt_component_index EQUAL -1)
      set (OpenCASCADE_${_occt_component}_FOUND FALSE)
      if (OpenCASCADE_FIND_REQUIRED_${_occt_component})
        set (OpenCASCADE_FOUND FALSE)
        string (APPEND OpenCASCADE_NOTFOUND_MESSAGE "Unsupported required component: ${_occt_component}. ")
      endif()
    else()
      set (OpenCASCADE_${_occt_component}_FOUND TRUE)
      list (APPEND _occt_requested_modules "${_occt_component}")
    endif()
  endforeach()
else()
  set (_occt_requested_modules ${OpenCASCADE_MODULES})
endif()
if (NOT OpenCASCADE_FOUND)
  return()
endif()

if (NOT OpenCASCADE_ALREADY_INCLUDED)
  set (OpenCASCADE_ALREADY_INCLUDED 1)
  file (GLOB _occt_config_files "${CMAKE_CURRENT_LIST_DIR}/OpenCASCADECompileDefinitionsAndFlags-*.cmake")
  foreach (_occt_file IN LISTS _occt_config_files)
    include ("${_occt_file}")
  endforeach()
endif()

if (TRUE)
set (_occt_dependencies_FoundationClasses )
set (_occt_dependencies_ModelingData FoundationClasses)
set (_occt_dependencies_ModelingAlgorithms FoundationClasses;ModelingData)
set (_occt_dependencies_Visualization FoundationClasses;ModelingData;ModelingAlgorithms)
set (_occt_dependencies_ApplicationFramework FoundationClasses;ModelingData;ModelingAlgorithms;Visualization)
set (_occt_dependencies_DataExchange FoundationClasses;ModelingData;ModelingAlgorithms;ApplicationFramework;Visualization)

  set (_occt_import_modules ${_occt_requested_modules})
  foreach (_occt_module IN LISTS _occt_requested_modules)
    list (APPEND _occt_import_modules ${_occt_dependencies_${_occt_module}})
  endforeach()
  foreach (_occt_module IN LISTS OpenCASCADE_MODULES)
    list (FIND _occt_import_modules "${_occt_module}" _occt_module_index)
    if (NOT _occt_module_index EQUAL -1)
      include ("${CMAKE_CURRENT_LIST_DIR}/OpenCASCADE${_occt_module}Targets.cmake")
    endif()
  endforeach()
elseif (_occt_requested_modules)
  include ("${CMAKE_CURRENT_LIST_DIR}/OpenCASCADETargets.cmake")
endif()
