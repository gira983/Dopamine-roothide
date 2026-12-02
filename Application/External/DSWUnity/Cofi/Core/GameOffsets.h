#ifndef GameOffsets_h
#define GameOffsets_h

// ======================================================================
//  GameOffsets — RUNTIME REGISTRY (Task 17: offsets do server cấp).
//
//  KHÔNG còn một offset nào được hard-code trong app. Mọi giá trị khởi
//  tạo = 0 và CHỈ được đổ vào bởi Core/OffsetRegistry.mm sau khi client
//  fetch action=offsets từ server và verify chữ ký ECDSA thành công
//  (key hợp lệ + session lease còn hạn + device_binding khớp).
//
//  Hệ quả: app build ra mà không có key hợp lệ thì ESP/Aim đọc toàn
//  offset 0 → không đọc/ghi được dữ liệu game → không hoạt động. Key
//  bị revoke/expired giữa phiên → OffsetRegistry reset về 0 → chết ngay.
//
//  Tên + kiểu biến GIỮ NGUYÊN so với bản cũ (108 call-site không đổi).
//  Value gốc đã chuyển lên server: includes/offsets_data.php (seed) →
//  bảng license_offsets (admin → Offsets để cập nhật khi game update).
//
//  BytePlayerDictionaryEntry là layout struct compile-time (không phải
//  bí mật) — giữ nguyên; 2 kiểm tra compile-time cũ chuyển thành runtime
//  check trong OffsetRegistry (BytePlayerEntrySize/Value phải khớp struct,
//  sai thì từ chối payload — fail-closed).
// ======================================================================

#include <cstddef>
#include <cstdint>

namespace GameOffsets {

/* Bản bản game của bộ offset hiện có — filled bởi OffsetRegistry. */
inline char ExpectedGameVersion[32] = "1.132.1";

inline uint64_t GameFacadeTypeInfo = 0xBB46A50ULL;
inline uint64_t GameVarDefTypeInfo = 0xBB46AF8ULL;
inline uint64_t Il2CppClassStaticFields = 0xB8ULL;
inline uint64_t GameFacadeCurrentGame = 0x0ULL;
inline uint64_t GameFacadeCurrentMatchGame = 0x8ULL;
inline uint64_t GameFacadeIsObserver = 0x153ULL;
inline uint64_t GameFacadeIsMatchStarted = 0x209ULL;
inline uint64_t BaseGameHasInited = 0x80ULL;
inline uint64_t BaseGameHasLoadingFailed = 0x81ULL;
inline uint64_t BaseGameHasFixedUpdated = 0x82ULL;
inline uint64_t BaseGameSceneLoaded = 0x83ULL;
inline uint64_t BaseGameIsPaused = 0x84ULL;
inline uint64_t BaseGameIsMatchEnd = 0x8CULL;
inline uint64_t MatchGameMatch = 0x90ULL;
inline uint64_t MatchGameGRIDataPool = 0xD0ULL;
inline uint64_t MatchGameCameraControllerManager = 0xD8ULL;
inline uint64_t CameraControllerManagerGameCamera = 0x20ULL;
inline uint64_t CameraControllerManagerAltCamera = 0x28ULL;
inline uint64_t MatchLocalPlayer = 0xD8ULL;
inline uint64_t MatchShortIdToPlayers = 0x148ULL;
inline uint64_t EntityIsRecycle = 0x28ULL;
inline uint64_t EntityCachedTransform = 0x58ULL;
inline uint64_t EntityPRIReceivedFirstTime = 0x68ULL;
inline uint64_t PlayerPRIDataPool = 0x70ULL;
inline uint64_t PlayerIsDead = 0x7CULL;
inline uint64_t PlayerUGCStartFiring = 0x259ULL;
inline uint64_t PlayerIsInZeppelin = 0x2ECULL;
inline uint64_t PlayerLastStartFireTime = 0x37CULL;
inline uint64_t PlayerMainCameraTransform = 0x3E8ULL;
inline uint64_t PlayerId = 0x408ULL;
inline uint64_t PlayerNickName = 0x490ULL;
inline uint64_t PlayerOriginalNickName = 0x498ULL;
inline uint64_t PlayerIsClientBot = 0x4A0ULL;
inline uint64_t PlayerAvatarInitialized = 0x4C0ULL;
inline uint64_t PlayerIsInVehicle = 0x4F8ULL;
inline uint64_t PlayerAimRotation = 0x614ULL;
inline uint64_t PlayerAimRotationAux = 0x628ULL;
inline uint64_t PlayerModelVisibilityState = 0xAD0ULL;
inline uint64_t PlayerIsKnockedDownBleed = 0x1258ULL;
inline uint64_t PlayerIsKnockDownBleedingFromGS = 0x1259ULL;
inline uint64_t PlayerCurrentAimRotation = 0x1A8CULL;
inline uint64_t PlayerBeingRescuredState = 0x1CA2ULL;
inline uint64_t PlayerPhysXData = 0x1D48ULL;
inline uint64_t PhysXStateClassRef = 0x20ULL;
inline uint64_t PhysXGhgState = 0x10ULL;
inline uint64_t PlayerHeadNode = 0x6A0ULL;
inline uint64_t PlayerHipNode = 0x6A8ULL;
inline uint64_t PlayerLeftAnkleNode = 0x6D8ULL;
inline uint64_t PlayerRightAnkleNode = 0x6E0ULL;
inline uint64_t PlayerLeftToeNode = 0x6E8ULL;
inline uint64_t PlayerRightToeNode = 0x6F0ULL;
inline uint64_t PlayerLeftShoulderNode = 0x708ULL;
inline uint64_t PlayerRightShoulderNode = 0x710ULL;
inline uint64_t PlayerRightHandNode = 0x718ULL;
inline uint64_t PlayerLeftHandNode = 0x720ULL;
inline uint64_t PlayerRightForeArmNode = 0x728ULL;
inline uint64_t PlayerLeftForeArmNode = 0x730ULL;
inline uint64_t PlayerSpineBone = 0x9E8ULL;
inline uint64_t PlayerHeadBone = 0xA00ULL;
inline uint64_t PlayerHipsBone = 0xA08ULL;
inline uint64_t GameVarDefSensitivityBlock = 0x1140ULL;
inline uint64_t GameVarDefRotationSensitivityMax = 0x1144ULL;
inline uint64_t GameVarDefAimRotationSensitivityMin = 0x1148ULL;
inline uint64_t GameVarDefAimRotationSensitivityMax = 0x114CULL;
inline uint64_t PlayerAuxAimResetTime = 0xE38ULL;
inline uint64_t PlayerMinAngleX = 0xE3CULL;
inline uint64_t PlayerMaxAngleX = 0xE40ULL;
inline uint64_t PlayerPhysicalCCT = 0x268ULL;
inline uint64_t PhysicalCCTVelocity = 0x17CULL;
inline uint64_t PlayerInventoryManager = 0x740ULL;
inline uint64_t InventoryItemOnHand = 0xA0ULL;
inline uint64_t WeaponRepItem = 0x768ULL;
inline uint64_t WeaponRange = 0x1F4ULL;
inline uint64_t WeaponFireInterval = 0x1F8ULL;
inline uint64_t WeaponFullDamageDistance = 0x208ULL;
inline uint64_t WeaponIsSingleShot = 0x27CULL;
inline uint64_t DictionaryEntries = 0x18ULL;
inline uint64_t DictionaryCount = 0x20ULL;
inline uint64_t ArrayLength = 0x18ULL;
inline uint64_t ArrayItems = 0x20ULL;
inline uint64_t BytePlayerEntryValue = 0x10ULL;
inline uint64_t BytePlayerEntrySize = 0x18ULL;
inline uint64_t StringLength = 0x10ULL;
inline uint64_t StringFirstChar = 0x14ULL;
inline uint64_t ReplicationDataPoolData = 0x10ULL;
inline uint64_t ReplicationDataGroup = 0x10ULL;
inline uint64_t ReplicationDataValue = 0x18ULL;
inline uint64_t TransformNodeTransform = 0x10ULL;
inline int PriVarScope = 0;
inline int PriVarFire = 0;
inline uint32_t ReplicationGroupUInt8 = 1U;
inline uint32_t ReplicationGroupUInt16 = 3U;
inline uint32_t ReplicationGroupUInt32 = 5U;
inline uint32_t PhysXPoseSkyDiving = 5U;
inline uint32_t PhysXPoseKnockDown = 8U;
inline uint32_t PhysXPoseParachuteFalling = 31U;
inline uint64_t UnityObjectCachedPtr = 0x10ULL;
inline uint64_t TransformAccess = 0x38ULL;
inline uint64_t TransformIndex = 0x40ULL;
inline uint64_t TransformData = 0x18ULL;
inline uint64_t TransformParents = 0x20ULL;
inline uint64_t BitArrayBooleanValue = 0x10ULL;
inline uint64_t BitArrayBooleanInitialValue = 0x14ULL;
inline uint64_t BitArrayBooleanMode = 0x18ULL;
inline int32_t BitArrayBooleanAndTrue = 0;
inline int32_t BitArrayBooleanOrTrue = 1;

} // namespace GameOffsets

struct BytePlayerDictionaryEntry {
    int32_t hashCode;
    int32_t next;
    uint8_t key;
    uint8_t padding[7];
    uint64_t value;
};

#endif
