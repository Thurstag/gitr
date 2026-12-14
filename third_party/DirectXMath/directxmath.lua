-- Copyright (c) Microsoft Corporation.
-- Licensed under the MIT License.
-- https://go.microsoft.com/fwlink/?LinkID=615560

directxmath = {}

---@param matrix mat4x4
---@return quat
function directxmath.quat_from_mat4x4(matrix)
    return directxmath.quat_from_transform_matrix({
        matrix.row1.x, matrix.row1.y, matrix.row1.z, matrix.row1.w,
        matrix.row2.x, matrix.row2.y, matrix.row2.z, matrix.row2.w,
        matrix.row3.x, matrix.row3.y, matrix.row3.z, matrix.row3.w,
        matrix.row4.x, matrix.row4.y, matrix.row4.z, matrix.row4.w,
    })
end

---@param matrix Matrix4x4
---@return quat
function directxmath.quat_from_transform_matrix(matrix)
    --- Based on QuaternionRotationMatrix

    local q = quat()
    local       r22 = matrix[11]
    if (r22 <= 0.0) then -- x^2 + y^2 >= z^2 + w^2
        local dif10 = matrix[6] - matrix[1]
        local omr22 = 1.0 - r22
        if (dif10 <= 0.0) then -- x^2 >= y^2
            local fourXSqr = omr22 - dif10
            local inv4x    = 0.5 / math.sqrt(fourXSqr)
            q.x         = fourXSqr * inv4x
            q.y         = (matrix[2] + matrix[5]) * inv4x
            q.z         = (matrix[3] + matrix[9]) * inv4x
            q.w         = (matrix[7] - matrix[10]) * inv4x
        else -- y^2 >= x^2
            local fourYSqr = omr22 + dif10
            local inv4y    = 0.5 / math.sqrt(fourYSqr)
            q.x         = (matrix[2] + matrix[5]) * inv4y
            q.y         = fourYSqr * inv4y
            q.z         = (matrix[7] + matrix[10]) * inv4y
            q.w         = (matrix[9] - matrix[3]) * inv4y
        end
    else -- z^2 + w^2 >= x^2 + y^2
        local sum10 = matrix[6] + matrix[1]
        local opr22 = 1.0 + r22
        if (sum10 <= 0.0) then -- z^2 >= w^2
            local fourZSqr = opr22 - sum10
            local inv4z    = 0.5 / math.sqrt(fourZSqr)
            q.x         = (matrix[3] + matrix[9]) * inv4z
            q.y         = (matrix[7] + matrix[10]) * inv4z
            q.z         = fourZSqr * inv4z
            q.w         = (matrix[2] - matrix[5]) * inv4z
        else -- w^2 >= z^2
            local fourWSqr = opr22 + sum10
            local inv4w    = 0.5 / math.sqrt(fourWSqr)
            q.x         = (matrix[7] - matrix[10]) * inv4w
            q.y         = (matrix[9] - matrix[3]) * inv4w
            q.z         = (matrix[2] - matrix[5]) * inv4w
            q.w         = fourWSqr * inv4w
        end
    end
    return q
end

---@param quat quat
---@return mat4x4
function directxmath.transform_matrix_from_quat(quat)
    --- Based on MatrixRotationQuaternion

    local qx  = quat.x
    local qxx = qx * qx

    local qy  = quat.y
    local qyy = qy * qy

    local qz  = quat.z
    local qzz = qz * qz

    local qw = quat.w

    local M = mat4x4()
    M.side = vec3(  1.0 - 2.0 * qyy - 2.0 * qzz,
                    2.0 * qx * qy + 2.0 * qz * qw,
                    2.0 * qx * qz - 2.0 * qy * qw)

    M.up = vec3(    2.0 * qx * qy - 2.0 * qz * qw,
                    1.0 - 2.0 * qxx - 2.0 * qzz,
                    2.0 * qy * qz + 2.0 * qx * qw)

    M.look = vec3(  2.0 * qx * qz + 2.0 * qy * qw,
                    2.0 * qy * qz - 2.0 * qx * qw,
                    1.0 - 2.0 * qxx - 2.0 * qyy)

    return M
end
