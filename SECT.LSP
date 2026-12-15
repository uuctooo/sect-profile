;;; ==========================================================================
;;; SECT.LSP  --  地形图切剖面
;;; 目标环境：AutoCAD 2012 (Visual LISP / 经典 DCL)，无第三方依赖
;;;
;;; 约定：
;;;   1. 等高线为二维多段线/多段线，高程优先取“标高”属性（DXF 38 或 ActiveX Elevation），
;;;      兼容顶点 Z 存储高程的情况
;;;   2. 剖线可为 LINE / LWPOLYLINE / POLYLINE
;;;   3. 剖面画在当前图中，水平比例 1:1，垂直放大倍数在界面中调整（默认 1）
;;;   4. 采样点记录结构：(里程 高程 来源 平面交点 备注)
;;;      来源为 "自动" / "端点" / "手工"；平面交点可为 nil；
;;;      备注为字符串（第 5 元素，nth 4），可为空；旧数据缺此元素时视为无备注
;;;
;;; 命令：SECT
;;; DCL 已内嵌在本文件中：运行时写出到系统临时目录再加载，无需 SECT.DCL 文件，
;;; 也无需把任何目录加入 AutoCAD 支持文件搜索路径（单文件分发）。
;;; 独立的 SECT.DCL 仅作为备份/参考保留，程序不依赖它。
;;; ==========================================================================

(vl-load-com)

;; ---------------------------- 全局状态 -------------------------------------
(setq *SECT-TOL*       0.05)     ; 里程去重容差
(setq *SECT-DCL*       nil)      ; 本次运行时临时 DCL 的完整路径
(setq *SECT-DCL-TMP*   nil)      ; 临时 DCL 路径（用于结束时清理）
(setq *SECT-OLDERR*    nil)
(setq *SECT-OLDECHO*   nil)
(setq *SECT-OLDOS*     nil)
(setq *SECT-DCLID*     nil)
(setq *SECT-MARK*      nil)      ; 平面剖线上的当前点标记（圆）
(setq *SECT-XLINE1*    nil)      ; 高亮十字：水平线
(setq *SECT-XLINE2*    nil)      ; 高亮十字：垂直线
(setq *SECT-MARK2*     nil)      ; 兼容旧变量，已不再使用
(setq *SECT-SEGS*      nil)      ; 剖线的线段表，用于按里程定位平面点
(setq *SECT-OBJS*      nil)      ; 已绘制剖面对象，用于重建
(setq *SECT-AUTO*      nil)      ; 自动计算结果（恢复自动用）
(setq *SECT-WORK*      nil)      ; 界面中正在编辑的副本
(setq *SECT-PTS*       nil)      ; 最终确认的数据
(setq *SECT-IDX*       0)
(setq *SECT-X0*        0.0)
(setq *SECT-Y0*        0.0)
(setq *SECT-ZMIN*      0.0)
(setq *SECT-ZMAX*      0.0)
(setq *SECT-KH*        1.0)      ; 水平比例
(setq *SECT-KV*        1.0)      ; 垂直放大
(setq *SECT-TOTAL*     0.0)      ; 剖线总长（里程终点）
(setq *SECT-VIEW-CTR*  nil)      ; 栏选前保存的视图中心（UCS）
(setq *SECT-VIEW-SIZE* 0.0)      ; 栏选前保存的视图高度
(setq *SECT-VIEW-SAVED* nil)     ; 是否处于临时缩放状态（异常时兜底恢复）
(setq *SECT-REDRAW-SHRINK* nil)  ; 旧版强制重绘时的微小缩放方向（避免累积漂移）
(setq *SECT-REVERSED* nil)      ; 剖面是否已换向（左右镜像）

;; ---------------------------- 内嵌 DCL -------------------------------------
;; 由 SECT_src.dcl 逐行转换而来（80 行）。改界面时改 SECT_src.dcl 后需重新生成此列表。
;; 写出到系统临时目录（TMP/TEMP 环境变量），不经支持文件搜索路径，故单 SECT.LSP 即可运行。
(setq *SECT-DCL-LINES*
  '(
    "SECT : dialog {"
    "  label = \"地形剖面生成\";"
    "  : column {"
    "    : row {"
    "      : list_box {"
    "        key = \"pts\";"
    "        label = \"序号 / 里程 / 高程 / 来源 / 备注\";"
    "        width = 40;"
    "        height = 14;"
    "        multiple_select = false;"
    "      }"
    "      : column {"
    "        : edit_box {"
    "          key = \"dist\";"
    "          label = \"里程:\";"
    "          edit_width = 10;"
    "          is_enabled = false;"
    "        }"
    "        : edit_box {"
    "          key = \"elev\";"
    "          label = \"高程:\";"
    "          edit_width = 10;"
    "        }"
    "        : edit_box {"
    "          key = \"note\";"
    "          label = \"备注:\";"
    "          edit_width = 10;"
    "        }"
    "        : edit_box {"
    "          key = \"kv\";"
    "          label = \"垂直放大:\";"
    "          edit_width = 8;"
    "          value = \"1\";"
    "        }"
    "        spacer_1;"
    "        : button {"
    "          key = \"mod\";"
    "          label = \"修改\";"
    "        }"
    "        : button {"
    "          key = \"del\";"
    "          label = \"删除\";"
    "        }"
    "        : button {"
    "          key = \"pick\";"
    "          label = \"新增\";"
    "        }"
    "        : button {"
    "          key = \"reset\";"
    "          label = \"恢复自动\";"
    "        }"
    "        : button {"
    "          key = \"zoomin\";"
    "          label = \"放大视图\";"
    "        }"
    "        : button {"
    "          key = \"zoomout\";"
    "          label = \"缩小视图\";"
    "        }"
    "        : toggle {"
    "          key = \"rev\";"
    "          label = \"剖面换向\";"
    "          value = \"0\";"
    "        }"
    "      }"
    "    }"
    "    : row {"
    "      : text {"
    "        key = \"info\";"
    "        label = \"共 0 点\";"
    "        width = 40;"
    "      }"
    "      : button {"
    "        key = \"accept\";"
    "        label = \"确定\";"
    "        is_default = true;"
    "      }"
    "      : button {"
    "        key = \"cancel\";"
    "        label = \"取消\";"
    "        is_cancel = true;"
    "      }"
    "    }"
    "  }"
    "}"
  )
)

;; 把内嵌 DCL 写出到系统临时目录，成功返回完整路径，失败返回 nil。
;; 不指定目录参数，让 vl-filename-mktemp 使用 TMP/TEMP（用户级临时目录，普通权限即可写）。
;; 防护：先检查 open 是否成功（中文用户名/权限异常时不会崩）；write-line 按字节写入，
;;       交付版为 GBK，故写出的 DCL 也是 GBK，与 CAD 的 ANSI 读取一致。
(defun SECT-DCL-PREPARE (/ path fd)
  (setq path (vl-filename-mktemp nil nil ".dcl"))
  (if (null path)
    (progn (princ "\n错误：无法生成临时 DCL 文件名，请检查 TEMP/TMP 环境变量。") nil)
    (progn
      (setq fd (open path "w"))
      (if (null fd)
        (progn
          (princ "\n错误：无法写入临时 DCL，请检查 TEMP/TMP 目录写入权限。")
          nil
        )
        (progn
          (foreach line *SECT-DCL-LINES* (write-line line fd))
          (close fd)
          path
        )
      )
    )
  )
)

;; 删除本次生成的临时 DCL（在 unload_dialog 之后调用）。
(defun SECT-DCL-REMOVE ()
  (if (and *SECT-DCL-TMP* (= (type *SECT-DCL-TMP*) 'STR))
    (progn
      (vl-catch-all-apply 'vl-file-delete (list *SECT-DCL-TMP*))
      (setq *SECT-DCL-TMP* nil)
    )
  )
)

;; ---------------------------- 基础工具 -------------------------------------
(defun SECT-NUM (x) (if (numberp x) x 0.0))

;; 数值转字符串但不补尾零：1.0 -> "1"，1.25 -> "1.25"，0.0 -> "0"
;; 小数点字符按当前区域设置从 rtos 推断，避免依赖固定的 "."
(defun SECT-FMTNUM (x / s n sep)
  (setq sep (substr (rtos 1.1 2 1) 2 1))
  (setq s (rtos (SECT-NUM x) 2 6))
  (setq n (strlen s))
  (while (and (> n 0) (= (substr s n 1) "0"))
    (setq s (substr s 1 (1- n))
          n (1- n))
  )
  (if (and (> n 0) (= (substr s n 1) sep))
    (setq s (substr s 1 (1- n)))
  )
  (if (= s "") (setq s "0"))
  s
)

;; AutoLISP 没有 Common Lisp 的 floor；fix 对负数向零取整，这里补真正的向下取整
(defun SECT-FLOOR (x / n)
  (setq n (fix x))
  (if (< x n) (setq n (1- n)))
  n
)

;; 向上取整：借 SECT-FLOOR 实现，避免依赖未定义的 ceiling
(defun SECT-CEIL (x) (- 0.0 (SECT-FLOOR (- 0.0 x))))

;; 读取等高线高程：优先 ActiveX Elevation（即“标高”属性），
;; 再取 DXF 组码 38，最后兼容写在顶点 Z 上的情况。
(defun SECT-GET-ELEV (en ed / typ obj v x p)
  (setq typ (cdr (assoc 0 ed)))
  (setq v nil)
  (if (= typ "LWPOLYLINE")
    (progn
      (setq obj (vlax-ename->vla-object en))
      (if (vlax-property-available-p obj "Elevation")
        (progn
          (setq v (SECT-NUM (vlax-get-property obj "Elevation")))
          (if (equal v 0.0 1e-9) (setq v nil))
        )
      )
    )
  )
  (if (null v) (setq v (cdr (assoc 38 ed))))
  ;; 组码 38 为 0 或缺失时，检查顶点 Z（部分软件把标高写在顶点里）
  (if (or (null v) (not (numberp v)) (equal (SECT-NUM v) 0.0 1e-9))
    (progn
      (setq x ed)
      (while (and x (null v))
        (setq p (car x))
        (if (and (= (car p) 10) (> (length p) 3))
          (if (not (equal (SECT-NUM (nth 3 p)) 0.0 1e-9))
            (setq v (nth 3 p))
          )
        )
        (setq x (cdr x))
      )
    )
  )
  ;; 旧式多段线：取第一个 VERTEX 的 Z（仅 POLYLINE 有子实体，避免误遍历全图）
  (if (and (= typ "POLYLINE") (or (null v) (not (numberp v))))
    (progn
      (setq x (entnext en))
      (while (and x (null v))
        (if (= (cdr (assoc 0 (entget x))) "VERTEX")
          (progn
            (setq p (cdr (assoc 10 (entget x))))
            (if (and p (> (length p) 2)) (setq v (caddr p)))
          )
        )
        (setq x (entnext x))
      )
    )
  )
  (SECT-NUM v)
)

;; 判断多段线是否被“拟合/平滑”：
;;   DXF 70 位 2 = 曲线拟合顶点已添加，位 4 = 样条拟合顶点已添加；
;;   旧式 POLYLINE 另有组码 75 = 5(二次B样条)/6(三次B样条)/8(Bezier)。
;;   （AutoCAD DXF 参考已核验）
;; 这类实体的顶点表里含有 AutoCAD 自动插入的控制点，它们在图上选中时
;; 显示为“拉伸顶点”虚线，并不是可见曲线本身，不能直接拿来求交。
(defun SECT-FIT-P (ed / fl sm)
  (setq fl (cdr (assoc 70 ed)))
  (setq sm (cdr (assoc 75 ed)))
  (or (and (numberp fl) (/= 0 (logand 6 (fix fl))))
      (and (numberp sm) (/= 0 (fix sm))))
)

;; 拟合多段线：按显示曲线采样取点（WCS 的 XY），绕开控制点/虚线顶点。
;; vlax-curve-getPointAtParam 在非整数参数处返回的是曲线上的点，
;; 每个整参数区间插 8 个子点，曲线在子区间内近似直线，剖面里程精度足够。
(defun SECT-CURVE-PTS (en / obj p0 p1 n sub i j pt pts)
  (setq obj (vlax-ename->vla-object en))
  (setq p0 (vlax-curve-getStartParam obj))
  (setq p1 (vlax-curve-getEndParam obj))
  (if (and (numberp p0) (numberp p1) (>= p1 p0))
    (progn
      (setq n (max 1 (fix (- p1 p0))))
      (setq sub 8 pts nil i 0)
      (while (< i n)
        (setq j 0)
        (while (< j sub)
          (setq pt (vlax-curve-getPointAtParam obj (+ i (/ (float j) sub))))
          (if pt (setq pts (cons (list (car pt) (cadr pt) 0.0) pts)))
          (setq j (1+ j))
        )
        (setq i (1+ i))
      )
      (setq pt (vlax-curve-getPointAtParam obj p1))
      (if pt (setq pts (cons (list (car pt) (cadr pt) 0.0) pts)))
      (reverse pts)
    )
    nil
  )
)

(defun SECT-CROSS (ax ay bx by) (- (* ax by) (* ay bx)))

;; AutoLISP 没有 copy-list，这里递归复制表（含嵌套表），避免共享子表
(defun SECT-COPY-REC (x)
  (cond ((null x) nil)
        ((atom x) x)
        (t (cons (SECT-COPY-REC (car x)) (SECT-COPY-REC (cdr x)))))
)

(defun SECT-COPY-LST (lst)
  (mapcar 'SECT-COPY-REC lst)
)

(defun SECT-REPLACE-NTH (n val lst / i out)
  (setq i 0 out nil)
  (foreach x lst
    (setq out (cons (if (= i n) val x) out))
    (setq i (1+ i))
  )
  (reverse out)
)

(defun SECT-DEL-NTH (n lst / i out)
  (setq i 0 out nil)
  (foreach x lst
    (if (/= i n) (setq out (cons x out)))
    (setq i (1+ i))
  )
  (reverse out)
)

;; 按里程升序把点 r 插入数据表，返回新表；相同里程时插到已有同里程点之后。
;; 数据行结构：(里程 高程 来源 平面点)，里程取 car。
(defun SECT-INSERT-SORTED (r lst / out added)
  (setq out nil added nil)
  (foreach x lst
    (if (and (not added) (< (car r) (car x)))
      (progn
        (setq out (cons r out))
        (setq added T)
      )
    )
    (setq out (cons x out))
  )
  (if (not added) (setq out (cons r out)))
  (reverse out)
)

;; 高程为 0 表示未取到有效标高，这类点不参与绘图
(defun SECT-ZERO-P (rec)
  (equal (SECT-NUM (cadr rec)) 0.0 1e-9)
)

;; 从点表中剔除高程为 0 的记录（其余记录原样保留）
(defun SECT-DEL-ZERO (lst)
  (vl-remove-if 'SECT-ZERO-P lst)
)

;; 二维线段求交：返回 (x y t)，t 为交点在 p1->p2 上的比例；平行/不相交返回 nil
(defun SECT-SEGINT (p1 p2 p3 p4 / x1 y1 x2 y2 x3 y3 x4 y4 den tpar upar)
  (setq x1 (car p1) y1 (cadr p1)
        x2 (car p2) y2 (cadr p2)
        x3 (car p3) y3 (cadr p3)
        x4 (car p4) y4 (cadr p4)
  )
  (setq den (SECT-CROSS (- x2 x1) (- y2 y1) (- x4 x3) (- y4 y3)))
  (if (> (abs den) 1e-9)
    (progn
      (setq tpar (/ (SECT-CROSS (- x3 x1) (- y3 y1) (- x4 x3) (- y4 y3)) den))
      (setq upar (/ (SECT-CROSS (- x3 x1) (- y3 y1) (- x2 x1) (- y2 y1)) den))
      (if (and (>= tpar -1e-7) (<= tpar 1.0000001)
               (>= upar -1e-7) (<= upar 1.0000001))
        (list (+ x1 (* tpar (- x2 x1)))
              (+ y1 (* tpar (- y2 y1)))
              tpar)
      )
    )
  )
)

;; 剔除点表中相邻重合的点：重合顶点会生成零长度段，并让 ssget "F" 的
;; 栏选折线在重合处退化、可能直接返回 nil，导致后续 ssname 报
;; “参数类型错误: lselsetp nil”。保留原始顺序，容差 1e-9。
(defun SECT-DEDUP-PTS (pts / out lastp p)
  (setq out nil lastp nil)
  (foreach p pts
    (if (or (null lastp) (> (distance p lastp) 1e-9))
      (progn (setq out (cons p out)) (setq lastp p))
    )
  )
  (reverse out)
)

;; 取多段线/直线的顶点（WCS 点），二维多段线的 Z 取组码 38 标高
(defun SECT-GETPOLY (en / ed typ elev pts e vet p x)
  (setq ed   (entget en))
  (setq typ  (cdr (assoc 0 ed)))
  (setq elev (SECT-GET-ELEV en ed))
  (setq pts  nil)
  (cond
    ((= typ "LWPOLYLINE")
      (if (SECT-FIT-P ed)
        ;; 拟合/平滑 ≠ 无：顶点表是控制点，改按显示曲线采样取点
        (setq pts (SECT-CURVE-PTS en))
        (progn
          (foreach x ed
            (if (= (car x) 10)
              (setq pts (cons (trans (list (cadr x) (caddr x) elev) en 0) pts))
            )
          )
          (setq pts (reverse pts))
        )
      )
    )
    ((= typ "POLYLINE")
      (if (SECT-FIT-P ed)
        ;; 旧式多段线同样可能是样条拟合，顶点子实体只是控制点
        (setq pts (SECT-CURVE-PTS en))
        (progn
          (setq e (entnext en))
          (while (and e (/= (cdr (assoc 0 (entget e))) "SEQEND"))
            (if (= (cdr (assoc 0 (entget e))) "VERTEX")
              (progn
                (setq p (cdr (assoc 10 (entget e))))
                (setq pts (cons (list (car p) (cadr p) elev) pts))
              )
            )
            (setq e (entnext e))
          )
          (setq pts (reverse pts))
        )
      )
    )
    ((= typ "LINE")
      (setq pts (list (trans (cdr (assoc 10 ed)) en 0)
                      (trans (cdr (assoc 11 ed)) en 0)))
    )
  )
  ;; 统一剔除相邻重合顶点：既避免零长度段，也让后续 ssget "F" 的栏选折线保持有效
  (SECT-DEDUP-PTS pts)
)

;; 把点表切成线段表：(起点 终点 累计起始里程 段长)
(defun SECT-PTSEGS (pts closed / out cum len pp)
  (if closed (setq pts (append pts (list (car pts)))))
  (setq cum 0.0 out nil)
  (while (cdr pts)
    (setq len (distance (car pts) (cadr pts)))
    (setq out (cons (list (car pts) (cadr pts) cum len) out))
    (setq cum (+ cum len))
    (setq pts (cdr pts))
  )
  (reverse out)
)

(defun SECT-CLOSED-P (en / v)
  ;; LINE 没有组码 70，不能把 SECT-NUM 的浮点缺省值 0.0 传给 logand
  ;; （否则报“参数类型错误: fixnump: 0.0”）；无该组码即视为非闭合。
  (setq v (cdr (assoc 70 (entget en))))
  (and (numberp v) (= 1 (logand 1 (fix v))))
)

;; 按里程在剖线上求平面点（保证高亮点始终落在剖线上、沿剖线方向移动）
(defun SECT-POINT-AT-DIST (segs d / res sg p0 p1 len tpar)
  (setq res nil)
  (foreach sg segs
    (if (and (null res)
             (>= d (- (caddr sg) 1e-7))
             (<= d (+ (caddr sg) (nth 3 sg) 1e-7)))
      (progn
        (setq p0 (car sg) p1 (cadr sg))
        (setq len (nth 3 sg))
        (setq tpar (if (> len 1e-9) (/ (- d (caddr sg)) len) 0.0))
        (setq tpar (max 0.0 (min 1.0 tpar)))
        (setq res (list (+ (car p0) (* tpar (- (car p1) (car p0))))
                        (+ (cadr p0) (* tpar (- (cadr p1) (cadr p0))))))
      )
    )
  )
  (if (null res)
    (if segs
      (setq res (list (car (car (last segs))) (cadr (car (last segs)))))
      (setq res (list 0.0 0.0))
    )
  )
  res
)

;; 平面拾取点投影到剖线，返回沿剖线的里程
(defun SECT-DIST-AT-POINT (segs pt / best bestd sg p0 p1 vx vy wx wy tpar proj dd)
  (setq best 1e20 bestd 0.0)
  (foreach sg segs
    (setq p0 (car sg) p1 (cadr sg))
    (setq vx (- (car p1) (car p0)) vy (- (cadr p1) (cadr p0)))
    (setq wx (- (car pt) (car p0)) wy (- (cadr pt) (cadr p0)))
    (setq tpar (/ (+ (* wx vx) (* wy vy)) (+ (* vx vx) (* vy vy) 1e-12)))
    (setq tpar (max 0.0 (min 1.0 tpar)))
    (setq proj (list (+ (car p0) (* tpar vx)) (+ (cadr p0) (* tpar vy))))
    (setq dd (distance (list (car pt) (cadr pt)) proj))
    (if (< dd best)
      (setq best dd bestd (+ (caddr sg) (* tpar (nth 3 sg))))
    )
  )
  bestd
)

;; 按里程从已有采样点线性插值高程（用于图上拾取时的初值）
(defun SECT-ELEV-AT-DIST (pts d / a b)
  (cond
    ((null pts) 0.0)
    ((<= d (car (car pts))) (cadr (car pts)))
    ((>= d (car (last pts))) (cadr (last pts)))
    (t
      (setq a (car pts) b (cadr pts))
      (while (and b (< (car b) d))
        (setq a b b (cadr (cdr (member b pts))))
      )
      (if b
        (+ (cadr a) (* (/ (- d (car a)) (- (car b) (car a)))
                       (- (cadr b) (cadr a))))
        (cadr a)
      )
    )
  )
)

;; ---------------------------- 采样计算 -------------------------------------
(defun SECT-COLLECT (elst segs / res elev cpts csegs hit d sorted out prev)
  (setq res nil)
  (foreach en elst
    (setq elev (SECT-GET-ELEV en (entget en)))
    (setq cpts (SECT-GETPOLY en))
    (setq csegs (SECT-PTSEGS cpts (SECT-CLOSED-P en)))
    (foreach cs csegs
      (foreach sg segs
        (setq hit (SECT-SEGINT (car sg) (cadr sg) (car cs) (cadr cs)))
        (if hit
          (progn
            (setq d (+ (caddr sg) (* (caddr hit) (nth 3 sg))))
            (setq res (cons (list d elev "自动"
                                  (list (car hit) (cadr hit)) "") res))
          )
        )
      )
    )
  )
  ;; 按里程排序并合并重复交点
  (setq sorted (vl-sort res '(lambda (a b) (< (car a) (car b)))))
  (setq out nil prev nil)
  (foreach r sorted
    (if (or (null prev) (> (- (car r) (car prev)) *SECT-TOL*))
      (progn (setq out (cons r out)) (setq prev r))
    )
  )
  (reverse out)
)

;; ---------------------------- 端点补点 -------------------------------------
;; 从已按里程升序排序的点表中，从一端向内找第一个高程非 0 的交点高程。
;; from-start=T 表示从起点端（表头）找，否则从终点端（表尾）找。
;; 全为 0 时返回 nil，由调用方退回最近点高程，保持原有行为。
(defun SECT-END-ELEV (srt from-start / seq z found)
  (setq seq (if from-start srt (reverse srt)))
  (setq z nil found nil)
  (foreach r seq
    (if (and (not found)
             (not (equal (SECT-NUM (cadr r)) 0.0 1e-9)))
      (progn (setq z (cadr r)) (setq found t))
    )
  )
  (if found z nil)
)

;; 剖线两端也作为采样点：高程取里程最近的自动交点；
;; 若端点附近已有交点（容差内），则不重复添加。
(defun SECT-HAS-NEAR (recs d / found)
  (setq found nil)
  (foreach r recs
    (if (< (abs (- (car r) d)) *SECT-TOL*) (setq found t))
  )
  found
)

(defun SECT-ADD-ENDPOINTS (recs segs total / srt p0 p1 z0 z1 zz)
  (if recs
    (progn
      (setq srt (vl-sort recs '(lambda (a b) (< (car a) (car b)))))
      ;; 端点高程取最近的“非 0”交点：若最近交点高程为 0，该端点会被
      ;; SECT-DEL-ZERO 连同其它 0 高程点一起删掉，使剖线缩短。故向内查找。
      (setq zz (SECT-END-ELEV srt T))
      (setq z0 (if zz zz (cadr (car srt))))
      (setq zz (SECT-END-ELEV srt nil))
      (setq z1 (if zz zz (cadr (last srt))))
      (setq p0 (SECT-POINT-AT-DIST segs 0.0))
      (setq p1 (SECT-POINT-AT-DIST segs total))
      (if (not (SECT-HAS-NEAR recs 0.0))
        (setq recs (append (list (list 0.0 z0 "端点"
                                      (list (car p0) (cadr p0)) "")) recs))
      )
      (if (not (SECT-HAS-NEAR recs total))
        (setq recs (append recs
                           (list (list total z1 "端点"
                                       (list (car p1) (cadr p1)) ""))))
      )
    )
  )
  recs
)

;; ---------------------------- 剖面换向 -------------------------------------
;; 剖面成果的横轴就是里程：X = X0 + d*KH。要左右镜像，需把所有里程
;; d 换成 total-d。为使平面高亮点仍落在真实交点，剖线段表也必须同步反向：
;;   段 (p0 p1 cum len) -> (p1 p0 total-cum-len len)，且段序反转。
;; 这样“换向后里程 d'=total-d 在新段表上求点”恰好等于原来的平面交点。
;; 换向是对合运算（做两次还原），故 toggle 勾选/取消各调用一次即可来回切换。
;; 记录结构：(里程 高程 来源 平面点 备注)

;; 把记录表反向：里程取补并按新里程升序重排；其余字段（含平面点）原样保留。
(defun SECT-REVERSE-RECS (recs / total out r)
  (setq total *SECT-TOTAL*)
  (setq out nil)
  (foreach r recs
    (setq out (cons (list (- total (car r)) (cadr r) (caddr r)
                          (nth 3 r) (nth 4 r)) out))
  )
  ;; 原表升序，取补后 cons 累积即重新得到升序，无需再排序
  out
)

;; 把剖线段表反向：段序反转、端点互换、累计里程取补。
(defun SECT-REVERSE-SEGS (segs / total out sg)
  (setq total *SECT-TOTAL*)
  (setq out nil)
  (foreach sg segs
    ;; sg = (p0 p1 cum len)；先 cons 反转段序，cum' = total - cum - len
    (setq out (cons (list (cadr sg) (car sg)
                          (- total (caddr sg) (nth 3 sg))
                          (nth 3 sg)) out))
  )
  out
)

;; 换向切换：一次性把当前工作数据、自动数据、剖线段表全部反向。
;; 数据是原地反转（非备份快照），故可反复勾选/取消且始终自洽；
;; *SECT-REVERSED* 仅用于让 toggle 状态与数据状态保持一致。
(defun SECT-REVERSE-TOGGLE ()
  (setq *SECT-WORK* (SECT-REVERSE-RECS *SECT-WORK*))
  (setq *SECT-AUTO* (SECT-REVERSE-RECS *SECT-AUTO*))
  (setq *SECT-SEGS* (SECT-REVERSE-SEGS *SECT-SEGS*))
  (setq *SECT-REVERSED* (not *SECT-REVERSED*))
)

;; ---------------------------- 剖面坐标 -------------------------------------
(defun SECT-PROFILE-PT (rec / d z)
  (setq d (car rec) z (cadr rec))
  (list (+ *SECT-X0* (* d *SECT-KH*))
        (+ *SECT-Y0* (* (- z *SECT-ZMIN*) *SECT-KV*))
        0.0)
)

;; 取“好看”的刻度步长，最大间隔限制为 10（高程跨度大时宁可多画刻度）
(defun SECT-NICESTEP (rng / e base m step)
  (if (<= rng 1e-9)
    1.0
    (progn
      (setq e    (SECT-FLOOR (/ (log (/ rng 5.0)) (log 10.0))))
      (setq base (expt 10.0 e))
      (setq m    (/ rng 5.0 base))
      (setq step (cond ((<= m 1.0) base)
                       ((<= m 2.0) (* 2.0 base))
                       ((<= m 5.0) (* 5.0 base))
                       (t          (* 10.0 base))))
      (min 10.0 step)
    )
  )
)

;; ---------------------------- 图层与图元 -----------------------------------
(defun SECT-LAYER (nm col)
  (if (not (tblsearch "LAYER" nm))
    (entmake (list '(0 . "LAYER")
                   '(100 . "AcDbSymbolTableRecord")
                   '(100 . "AcDbLayerTableRecord")
                   (cons 2 nm) (cons 70 0) (cons 62 col)
                   (cons 6 "CONTINUOUS")))
  )
)

(defun SECT-MKLINE (p1 p2 layer col)
  (entmake (list '(0 . "LINE")
                 '(100 . "AcDbEntity") (cons 8 layer) (cons 62 col)
                 '(100 . "AcDbLine")
                 (cons 10 p1) (cons 11 p2)))
  (entlast)
)

;; 竖直“实心/空心交替”色带：沿 x 处从 ystart 到 yt，按 seg 高画实心方块，块间留空。
;; ystart 对齐到第一个高程刻度，使每段端点落在刻度上；空心段靠通长外框形成轮廓。
(defun SECT-AXIS-BAR (x ystart yt seg w layer col / y y2 p1 p2 p3 p4 e)
  (setq y ystart)
  (while (< y (- yt 1e-6))
    (setq y2 (min (+ y seg) yt))
    (setq p1 (list (- x (* 0.5 w)) y  0.0)
          p2 (list (+ x (* 0.5 w)) y  0.0)
          p3 (list (+ x (* 0.5 w)) y2 0.0)
          p4 (list (- x (* 0.5 w)) y2 0.0))
    (setq e (entmake (list '(0 . "SOLID")
                           '(100 . "AcDbEntity") (cons 8 layer) (cons 62 col)
                           '(100 . "AcDbTrace")
                           (cons 10 p1) (cons 11 p2) (cons 12 p4) (cons 13 p3))))
    (if e (SECT-TRACK (entlast)))
    (setq y (+ y (* 2.0 seg)))   ; 画 seg 高，跳过 seg 高作为空心段
  )
)

(defun SECT-MKPLINE (pts layer col / el)
  ;; entmake 中顶点坐标须为整体点值 (10 x y)，不可拆成 DXF 的 10/20 两组
  (setq el (list '(0 . "LWPOLYLINE")
                 '(100 . "AcDbEntity") (cons 8 layer) (cons 62 col)
                 '(100 . "AcDbPolyline")
                 (cons 90 (length pts)) (cons 70 0)))
  (foreach p pts
    (setq el (append el (list (cons 10 (list (car p) (cadr p))))))
  )
  (if (entmake el) (entlast) nil)
)

;; 专用文字样式：使用系统 TrueType 字体“宋体”（SimSun，中文数字均可显示），避免图中 SHX 字体缺形
;; 导致“形 48 未定义 / 形 32 未定义”且文字不显示。
;; 注意：仅用 entmake/entmod 写组码 3 无法让 AutoCAD 识别 TrueType：
;;       写文件名 simsun.ttc 会显示黄色警示，写“宋体”会被当成 SHX 文件（窗口显示“宋体.shx”、
;;       “使用大字体”可勾选）。必须用 vla-SetFont 设置，它会同时写入 ACAD 扩展数据（XData），
;;       窗口才会显示：字体名“宋体”、字体样式“常规”可下拉、“使用大字体”不可勾选。
(defun SECT-INIT-STYLE (/ sty tss ts)
  (vl-load-com)
  (setq sty (tblobjname "STYLE" "SECT-TXT"))
  (if (null sty)
    (entmake (list '(0 . "STYLE")
                   '(100 . "AcDbSymbolTableRecord")
                   '(100 . "AcDbTextStyleTableRecord")
                   '(2 . "SECT-TXT")
                   '(70 . 0) '(40 . 0.0) '(41 . 1.0) '(50 . 0.0)
                   '(71 . 0) '(42 . 1.0)
                   '(3 . "simsun.ttc") '(4 . "")))
  )
  ;; 用 ActiveX 正式设为宋体 TrueType（每次绘图都纠正，兼容图中已有错误定义）。
  ;; 若环境不支持 ActiveX 则安全跳过，不影响绘图。
  (vl-catch-all-apply
    '(lambda ()
       (setq tss (vla-get-TextStyles (vla-get-ActiveDocument (vlax-get-acad-object))))
       (setq ts  (vla-item tss "SECT-TXT"))
       (vla-SetFont ts "宋体" :vlax-false :vlax-false 1 0)
     )
  )
)

(defun SECT-MKTEXT (p str h layer col / e)
  ;; TEXT 是 R13 之前的实体，不需要 100 子类标记；
  ;; 多余的 AcDbText 标记会让 entmake 静默返回 nil（不报错、也不建实体）。
  ;; 显式指定专用样式，避免继承当前 SHX 样式而缺形。
  (setq e (entmake (list '(0 . "TEXT")
                         (cons 8 layer) (cons 62 col)
                         (cons 7 "SECT-TXT")
                         (cons 10 p) (cons 40 h) (cons 1 str))))
  (if e (entlast) nil)
)

;; 居中文字：组码 72=1（水平居中）、11=第二对齐点（文字中心），
;; 41=宽度因子 0.7。第一对齐点 10 在 72 非 0 时被忽略，仍按规范给出同一点。
(defun SECT-MKTEXT-CENTER (p str h layer col / e)
  (setq e (entmake (list '(0 . "TEXT")
                         (cons 8 layer) (cons 62 col)
                         (cons 7 "SECT-TXT")
                         (cons 10 p) (cons 11 p) (cons 72 1) (cons 73 0)
                         (cons 40 h) (cons 41 0.7) (cons 1 str))))
  (if e (entlast) nil)
)

(defun SECT-TRACK (e)
  (if e (setq *SECT-OBJS* (cons e *SECT-OBJS*)))
  e
)

(defun SECT-CLEAR-OBJS ()
  (foreach e *SECT-OBJS*
    (if (and e (entget e)) (entdel e))
  )
  (setq *SECT-OBJS* nil)
)

;; ---------------------------- 当前点高亮 -----------------------------------
;; 交互期间剖面插入点尚未指定，因此高亮直接落在平面剖线上：
;; 按里程在剖线上定位，红色圆 + 红十字始终沿剖线方向移动。
;; 十字改用真实 LINE 实体（不再用 grdraw 临时矢量），换点时整体移动，不留残影。
(defun SECT-MOVE-LINE (en p1 p2 / ed obj)
  (if (and en (entget en))
    (progn
      (setq ed (entget en))
      (setq ed (subst (cons 10 p1) (assoc 10 ed) ed))
      (setq ed (subst (cons 11 p2) (assoc 11 ed) ed))
      (entmod ed)
      (entupd en)
      ;; 浩辰CAD 2027 新显示引擎下 entupd 仅把实体标记为待更新，实际重绘被推迟到
      ;; 下一个 UI 周期；模态 DCL 中十字线会停在上一焦点位置（圆因额外 redraw 高亮而不受影响）。
      ;; 用 vla-update 强制按数据库最新坐标立即重画；ActiveX 不可用时退回普通 redraw。
      (vl-catch-all-apply
        '(lambda ()
           (setq obj (vlax-ename->vla-object en))
           (vla-update obj)
         )
      )
      (redraw en)
    )
  )
)

(defun SECT-INIT-MARK (/ r p)
  ;; 先清掉可能残留的旧标记，避免重复打开界面时叠加
  (if (and *SECT-MARK*   (entget *SECT-MARK*))   (entdel *SECT-MARK*))
  (if (and *SECT-XLINE1* (entget *SECT-XLINE1*)) (entdel *SECT-XLINE1*))
  (if (and *SECT-XLINE2* (entget *SECT-XLINE2*)) (entdel *SECT-XLINE2*))
  (if (and *SECT-MARK2*  (entget *SECT-MARK2*))  (entdel *SECT-MARK2*))
  (SECT-LAYER "SECT-TEMP" 1)
  (setq r (max 0.5 (* 0.01 (max *SECT-TOTAL* 1.0))))
  (setq p (SECT-POINT-AT-DIST *SECT-SEGS* 0.0))
  (setq p (list (car p) (cadr p) 0.0))
  (entmake (list '(0 . "CIRCLE")
                 '(100 . "AcDbEntity") '(8 . "SECT-TEMP") '(62 . 1)
                 '(100 . "AcDbCircle") (cons 10 p) (cons 40 r)))
  (setq *SECT-MARK* (entlast))
  (setq *SECT-XLINE1* (SECT-MKLINE p p "SECT-TEMP" 1))
  (setq *SECT-XLINE2* (SECT-MKLINE p p "SECT-TEMP" 1))
  (setq *SECT-MARK2* nil)
)

;; 旧版显示刷新补丁（仅 AutoCAD 2012 之前启用）：
;; 2007~2011 在模态 DCL 对话框活动期间，entmod 会擦掉标记旧位置，但 entupd/redraw
;; 的重画请求被挂起，高亮点完全不显示；用户实测 ZoomCenter（缩放按钮）可触发整屏重绘。
;; ACADVER：2007=17.0s、2008=17.1s、2009=17.2s、2010=18.0s、2011=18.1s、2012=18.2s。
(defun SECT-LEGACY-REDRAW-P ()
  (< (atof (getvar "ACADVER")) 18.2)
)

;; 原地视图重设：用当前视图中心/高度调一次 ZoomCenter，强制整屏重绘。
;; 参数完全不变时 AutoCAD 可能判为无操作，故交替用 ±0.1% 的极小比例抖动；
;; 抖动方向交替，反复换点也不会累积缩放漂移。
(defun SECT-FORCE-VIEW-REDRAW (/ vc vs fac)
  (setq vc (getvar "VIEWCTR"))
  (setq vs (SECT-NUM (getvar "VIEWSIZE")))
  (setq fac (if *SECT-REDRAW-SHRINK* 1.001 0.999))
  (setq *SECT-REDRAW-SHRINK* (not *SECT-REDRAW-SHRINK*))
  (SECT-ZOOM-CENTER (trans vc 1 0) (* vs fac))
)

(defun SECT-HIGHLIGHT (/ rec ed p s a b c d pp zoomed)
  (if (and *SECT-MARK* *SECT-WORK*)
    (progn
      (setq rec (nth *SECT-IDX* *SECT-WORK*))
      (if rec
        (progn
          ;; 用里程在剖线上求点，保证手工加点/改里程后也落在剖线上
          (setq pp (SECT-POINT-AT-DIST *SECT-SEGS* (car rec)))
          (setq p (list (car pp) (cadr pp) 0.0))
          (setq ed (entget *SECT-MARK*))
          (entmod (subst (cons 10 p) (assoc 10 ed) ed))
          (entupd *SECT-MARK*)
          (redraw *SECT-MARK* 3)
          ;; 十字随圆一起移动，旧位置不留任何图形
          (setq s (* 1.6 (cdr (assoc 40 (entget *SECT-MARK*)))))
          (setq a (list (- (car p) s) (cadr p) 0.0))
          (setq b (list (+ (car p) s) (cadr p) 0.0))
          (setq c (list (car p) (- (cadr p) s) 0.0))
          (setq d (list (car p) (+ (cadr p) s) 0.0))
          (SECT-MOVE-LINE *SECT-XLINE1* a b)
          (SECT-MOVE-LINE *SECT-XLINE2* c d)
          ;; 剖线很长时当前点可能跑出视口，必要时平移视图使其可见；
          ;; 返回 T 表示已平移（整屏重绘已发生），无需再额外刷新。
          (setq zoomed (SECT-ENSURE-VISIBLE p))
          ;; 2007~2011：模态对话框期间 entupd 不画新位置，高亮点会消失。
          ;; 用与缩放按钮相同的 ZoomCenter 机制强制重绘；2012+ 已实测正常，零改动。
          (if (and (null zoomed) (SECT-LEGACY-REDRAW-P))
            (SECT-FORCE-VIEW-REDRAW)
          )
        )
      )
    )
  )
)

;; ---------------------------- 剖面绘制 -------------------------------------
;; 固定文字基准高：即刻度数字字高，同时作为所有文字布局偏移的基准。
;; 2026-12-01 起不再随图幅/垂直放大比例变化（原公式 max(1.0, 0.015*max(...))）。
(defun SECT-CHARH ()
  2.0
)

;; 由“整张图左下角”反推剖面插入基点 (X0 Y0)。
;; 相对剖面起点 (X0,Y0) 的图幅左/下边界：
;;   最左：左高程数字起点 xs-5.5h，而 xs=X0-2h，故 X0-7.5h（h 固定 2.0，即 15；数字宽度不精确计入）；
;;   最下：高程轴下端 ybot=Y0+(zbot-ZMIN)*KV，zbot=SECT-AXIS-BOTTOM-Z，
;;         故 Y0 = Ybot + (ZMIN-zbot)*KV（底部刻度数字那点下移不精确计入）。
;; 调用前须先按最终绘图数据算好 *SECT-ZMIN*/*SECT-ZMAX*。
(defun SECT-BASE-FROM-CORNER (bp / h step zbot)
  (setq h    (SECT-CHARH))
  (setq step (SECT-NICESTEP (- *SECT-ZMAX* *SECT-ZMIN*)))
  (setq zbot (SECT-AXIS-BOTTOM-Z step))
  (list (+ (car bp) (* 7.5 h))
        (+ (cadr bp) (* (- *SECT-ZMIN* zbot) *SECT-KV*)))
)

;; 高程轴下端：落在 step 的整数倍上，且比最低高程至少低一个整段。
;; ZMIN 恰在整刻度上时取 ZMIN-step，否则取 floor(ZMIN/step)-1 倍 step。
(defun SECT-AXIS-BOTTOM-Z (step)
  (* step (1- (SECT-FLOOR (/ *SECT-ZMIN* step))))
)

;; 高程轴顶：从下端刻度起，按整段长度向上累加，直到覆盖最高点。
;; 段长 = 一个高程刻度间隔，因此轴顶必落在整段边界上（可能高于最大高程）。
(defun SECT-AXIS-TOP (/ step barseg z ystart ymax nseg)
  (setq step   (SECT-NICESTEP (- *SECT-ZMAX* *SECT-ZMIN*)))
  (setq barseg (* step *SECT-KV*))
  (if (<= barseg 1e-9) (setq barseg 1.0))
  ;; 下端刻度（比最低高程至少低一段）对应的 Y，也是色带起点
  (setq z      (SECT-AXIS-BOTTOM-Z step))
  (setq ystart (+ *SECT-Y0* (* (- z *SECT-ZMIN*) *SECT-KV*)))
  (setq ymax   (+ *SECT-Y0* (* (- *SECT-ZMAX* *SECT-ZMIN*) *SECT-KV*)))
  ;; 整段数：向上取整并留一点数值容差，恰好落在边界时不额外加段
  (setq nseg (SECT-CEIL (- (/ (- ymax ystart) barseg) 1e-9)))
  (if (< nseg 1) (setq nseg 1))
  (+ ystart (* nseg barseg))
)

(defun SECT-DRAW-AXES (h / xs xe ytop ybot step barseg z ty ztop gap axisw)
  ;; 高程轴宽与刻度线外侧伸出长度为固定值（不再随 h 缩放），取 0.5。
  ;; 刻度线从内侧框线穿轴宽再向外伸 axisw，故总长 = 2*axisw = 1.0。
  ;; h 现恒为 2.0（固定刻度数字字高），故 gap/数字偏移等布局量也固定。
  (setq axisw 0.5)
  ;; 两侧高程轴相对剖面线外移，留出空隙；剖面线仍从 X0 到 X0+TOTAL*KH
  (setq gap (* 2.0 h))
  (setq xs   (- *SECT-X0* gap))
  (setq xe   (+ (+ *SECT-X0* (* *SECT-TOTAL* *SECT-KH*)) gap))
  (setq ytop (SECT-AXIS-TOP))

  ;; 左右高程轴：实心/空心交替色带，端点对齐高程刻度；两侧通长细线做外框
  (setq step   (SECT-NICESTEP (- *SECT-ZMAX* *SECT-ZMIN*)))
  (setq barseg (* step *SECT-KV*))        ; 一个实心/空心段 = 一个刻度间隔
  (if (<= barseg 1e-9) (setq barseg h))
  ;; 下端整段端点：比最低高程至少低一段，色带、外框与封口均从此处起
  (setq z    (SECT-AXIS-BOTTOM-Z step))
  (setq ybot (+ *SECT-Y0* (* (- z *SECT-ZMIN*) *SECT-KV*)))
  (SECT-AXIS-BAR xs ybot ytop barseg axisw "SECT-AXIS" 7)
  (SECT-AXIS-BAR xe ybot ytop barseg axisw "SECT-AXIS" 7)
  ;; 通长外框：轴线两侧各一根细线，围出色带轮廓（空心段即框内空白）
  ;; 框线位于 ±0.5*axisw，与色带边界重合
  (SECT-TRACK (SECT-MKLINE (list (- xs (* 0.5 axisw)) ybot 0.0)
                           (list (- xs (* 0.5 axisw)) ytop 0.0) "SECT-AXIS" 7))
  (SECT-TRACK (SECT-MKLINE (list (+ xs (* 0.5 axisw)) ybot 0.0)
                           (list (+ xs (* 0.5 axisw)) ytop 0.0) "SECT-AXIS" 7))
  (SECT-TRACK (SECT-MKLINE (list (- xe (* 0.5 axisw)) ybot 0.0)
                           (list (- xe (* 0.5 axisw)) ytop 0.0) "SECT-AXIS" 7))
  (SECT-TRACK (SECT-MKLINE (list (+ xe (* 0.5 axisw)) ybot 0.0)
                           (list (+ xe (* 0.5 axisw)) ytop 0.0) "SECT-AXIS" 7))
  ;; 底部封口直线：与最下端刻度线同高（对齐），不再是随意下移的里程轴基线
  (SECT-TRACK (SECT-MKLINE (list xs ybot 0.0) (list xe ybot 0.0) "SECT-AXIS" 7))

  ;; 高程刻度与数字：从下端整段端点逐段标到最高点，最低端同样有刻度数字
  (while (<= z (+ *SECT-ZMAX* 1e-6))
    (setq ty (+ *SECT-Y0* (* (- z *SECT-ZMIN*) *SECT-KV*)))
    ;; 内侧到内侧框线（左：xs+0.5axisw；右：xe-0.5axisw），穿过轴宽 axisw 后
    ;; 再向外伸出 axisw：外侧端点 xs-1.5axisw / xe+1.5axisw，总长 2*axisw = 1.0。
    (SECT-TRACK (SECT-MKLINE (list (- xs (* 1.5 axisw)) ty 0.0)
                             (list (+ xs (* 0.5 axisw)) ty 0.0) "SECT-AXIS" 7))
    (SECT-TRACK (SECT-MKLINE (list (- xe (* 0.5 axisw)) ty 0.0)
                             (list (+ xe (* 1.5 axisw)) ty 0.0) "SECT-AXIS" 7))
    (SECT-TRACK (SECT-MKTEXT (list (- xs (* 5.5 h)) (- ty (* 0.3 h)) 0.0)
                             (rtos z 2 1) h "SECT-TEXT" 7))
    (SECT-TRACK (SECT-MKTEXT (list (+ xe (* 0.8 h)) (- ty (* 0.3 h)) 0.0)
                             (rtos z 2 1) h "SECT-TEXT" 7))
    (setq z (+ z step))
  )

  ;; 轴顶封口：轴顶高于最后一个高程刻度时，在顶端补一根短线封住空心段。
  ;; 轴顶落在整刻度边界上，其高程按 Y 反算后照常标注，不会引起误解。
  (if (> (- ytop ty) 1e-6)
    (progn
      (SECT-TRACK (SECT-MKLINE (list (- xs (* 1.5 axisw)) ytop 0.0)
                               (list (+ xs (* 0.5 axisw)) ytop 0.0) "SECT-AXIS" 7))
      (SECT-TRACK (SECT-MKLINE (list (- xe (* 0.5 axisw)) ytop 0.0)
                               (list (+ xe (* 1.5 axisw)) ytop 0.0) "SECT-AXIS" 7))
      (setq ztop (+ *SECT-ZMIN* (/ (- ytop *SECT-Y0*) *SECT-KV*)))
      (SECT-TRACK (SECT-MKTEXT (list (- xs (* 5.5 h)) (- ytop (* 0.3 h)) 0.0)
                               (rtos ztop 2 1) h "SECT-TEXT" 7))
      (SECT-TRACK (SECT-MKTEXT (list (+ xe (* 0.8 h)) (- ytop (* 0.3 h)) 0.0)
                               (rtos ztop 2 1) h "SECT-TEXT" 7))
    )
  )
  ;; 已取消下部里程轴的竖向刻度线与数字
)

;; 备注标注：对每条有备注（第 5 元素非空）的最终数据点，
;; 在剖线该点向上画一根竖线，文字居中显示在竖线上端（宽度因子 0.7）。
(defun SECT-DRAW-NOTES (h / p x y lineh note noteh)
  (setq lineh (* 2.5 h))
  ;; 备注文字固定字高（不随 h 缩放；h 现恒为 2.0）
  (setq noteh 1.8)
  (foreach rec *SECT-PTS*
    (setq note (nth 4 rec))
    (if (and note (/= note ""))
      (progn
        (setq p (SECT-PROFILE-PT rec))
        (setq x (car p) y (cadr p))
        ;; 竖线：从剖线点到上方 lineh
        (SECT-TRACK (SECT-MKLINE (list x y 0.0)
                                 (list x (+ y lineh) 0.0)
                                 "SECT-TEXT" 7))
        ;; 文字：对齐点在竖线上端再抬 0.2h，水平中心对准竖线 x；字高固定 noteh
        (SECT-TRACK (SECT-MKTEXT-CENTER
                      (list x (+ y lineh (* 0.2 h)) 0.0)
                      note noteh "SECT-TEXT" 7))
      )
    )
  )
)

(defun SECT-DRAW (/ pts h ytop)
  ;; 不再删除已绘制的剖面：旧图保留，新图按本次指定的左下角另画一处。
  (SECT-INIT-STYLE)
  (SECT-LAYER "SECT-TERRAIN" 3)
  (SECT-LAYER "SECT-AXIS" 7)
  (SECT-LAYER "SECT-TEXT" 7)
  (setq pts (mapcar 'SECT-PROFILE-PT *SECT-PTS*))
  (if (> (length pts) 1)
    (SECT-TRACK (SECT-MKPLINE pts "SECT-TERRAIN" 3))
  )
  (setq h (SECT-CHARH))
  (SECT-DRAW-AXES h)
  (SECT-DRAW-NOTES h)
  ;; 标题随扩展后的轴顶定位，避免压到色带；字高固定 3.0（不随 h 缩放）
  (setq ytop (SECT-AXIS-TOP))
  (SECT-TRACK (SECT-MKTEXT
                (list *SECT-X0* (+ ytop (* 2.5 h)) 0.0)
                (strcat "地形剖面图   垂直放大 1:" (SECT-FMTNUM *SECT-KV*))
                3.0 "SECT-TEXT" 7))
  (princ)
)

;; ---------------------------- DCL 回调 -------------------------------------
(defun SECT-FILLINFO ()
  (set_tile "info"
    (strcat "共 " (itoa (length *SECT-WORK*))
            " 点，当前第 " (itoa (1+ *SECT-IDX*)) " 点"))
)

;; 重算高程范围：pts 为 nil 时按对话框编辑数据 *SECT-WORK*（含 0 高程供编辑），
;; 传入点表时按该表计算——确认绘图须传已剔除 0 高程的 *SECT-PTS*，
;; 否则 0 高程会把 ZMIN 拉低、使高程轴偏高。
(defun SECT-UPDATE-ZRANGE (pts / zs)
  (if (null pts) (setq pts *SECT-WORK*))
  (setq zs (mapcar 'cadr pts))
  (setq *SECT-ZMIN* (if zs (apply 'min zs) 0.0))
  (setq *SECT-ZMAX* (if zs (apply 'max zs) (+ *SECT-ZMIN* 10.0)))
)

;; DCL 的 list_box 没有设置滚动位置的 API。已核对其行为：
;;   set_tile 指向当前可见区之外的项时，DCL 把该项滚到可见区底边；
;;   set_tile 指向已在可见区内的项时，不改变当前滚动位置。
;; 故重建列表（滚动位置回到顶部）后，先选中目标项之后约半屏的一项把列表滚下去，
;; 目标项即进入可见区；再选回目标项，此时不再滚动，目标项完整显示在窗口中上部。
;; 注意：多次 set_tile 会累加选中（multiple_select），中间须清空，否则 jump 与 idx 同时高亮。
(defun SECT-LIST-FOCUS (idx n / rows jump)
  (setq rows 14)   ; 与 SECT.DCL 中 list_box "pts" 的 height = 14 保持一致
  (if (> n rows)
    (progn
      (setq jump (+ idx (fix (/ rows 2))))
      (if (>= jump n) (setq jump (1- n)))
      (if (> jump idx)
        (progn
          (set_tile "pts" (itoa jump))   ; 滚动到 jump，使其进入可见区
          (set_tile "pts" "")            ; 清空 jump 的选中（不改变滚动位置）
        )
      )
    )
  )
  (set_tile "pts" (itoa idx))            ; 只选中目标行
)

(defun SECT-FILLLIST (/ i)
  (SECT-UPDATE-ZRANGE nil)   ; 对话框内按编辑数据算，0 高程仍显示供修改
  (start_list "pts" 3)
  (setq i 0)
  (foreach r *SECT-WORK*
    (add_list (strcat (itoa i) "   "
                      (rtos (car r) 2 2) "   "
                      (rtos (cadr r) 2 2) "   "
                      (caddr r) "   "
                      (if (nth 4 r) (nth 4 r) "")))
    (setq i (1+ i))
  )
  (end_list)
  (if (null *SECT-WORK*)
    (setq *SECT-IDX* 0)
    (if (or (< *SECT-IDX* 0) (>= *SECT-IDX* (length *SECT-WORK*)))
      (setq *SECT-IDX* (1- (length *SECT-WORK*)))
    )
  )
  (SECT-LIST-FOCUS *SECT-IDX* (length *SECT-WORK*))
  (SECT-FILLINFO)
)

(defun SECT-FILLEDIT (/ r)
  (setq r (nth *SECT-IDX* *SECT-WORK*))
  (if r
    (progn
      (set_tile "dist" (rtos (car r) 2 3))
      (set_tile "elev" (rtos (cadr r) 2 3))
      (set_tile "note" (if (nth 4 r) (nth 4 r) ""))
    )
    (progn
      (set_tile "dist" "")
      (set_tile "elev" "")
      (set_tile "note" "")
    )
  )
)

(defun SECT-ON-SEL (v / i)
  (setq i (atoi v))
  (if (and (>= i 0) (< i (length *SECT-WORK*)))
    (setq *SECT-IDX* i)
  )
  (set_tile "pts" (itoa *SECT-IDX*))
  (SECT-FILLEDIT)
  (SECT-FILLINFO)
  (SECT-HIGHLIGHT)
)

(defun SECT-ON-KV (/ kv)
  (setq kv (atof (get_tile "kv")))
  (if (> kv 0.0) (setq *SECT-KV* kv))
  (SECT-HIGHLIGHT)
)

;; 应用高程修改：里程（car）沿用原值，不允许改；平面点按原里程重算。
;; 高程改为 0 视为删除该点（沿用既有规则）。供“修改”按钮与高程框失焦回调共用。
(defun SECT-APPLY-ELEV (/ z old d r)
  (setq old (nth *SECT-IDX* *SECT-WORK*))
  (if old
    (progn
      (setq d (car old))
      (setq z (atof (get_tile "elev")))
      ;; 高程改为 0：视为删除该点，而不是保留一个 0 高程数据
      (if (equal z 0.0 1e-9)
        (SECT-ON-DEL)
        (progn
          ;; 改高程不动里程与备注；备注取原值（兼容旧数据缺第 5 元素）
          (setq r (list d z "手工"
                        (SECT-POINT-AT-DIST *SECT-SEGS* d) (nth 4 old)))
          (setq *SECT-WORK* (SECT-REPLACE-NTH *SECT-IDX* r *SECT-WORK*))
          (SECT-FILLLIST)
          (SECT-FILLEDIT)
          (SECT-HIGHLIGHT)
        )
      )
    )
  )
)

;; 高程框失焦回调（$reason=2：Tab 或点到别的控件；=1：回车）。
;; 只要当前行高程与框内值确有差异才应用修改，避免无变化时反复重建列表；
;; 框内为空（按 Delete 清空）视为无有效输入，忽略——不复活已取消的“清空删行”。
(defun SECT-ON-ELEV (why / old z txt)
  (if (member why '(1 2))
    (progn
      (setq old (nth *SECT-IDX* *SECT-WORK*))
      (setq txt (get_tile "elev"))
      (if (and old txt (/= txt ""))
        (progn
          (setq z (atof txt))
          ;; 用容差比较差异；高程为 0 也交由 SECT-APPLY-ELEV 按删除处理
          (if (not (equal z (cadr old) 1e-9))
            (SECT-APPLY-ELEV)
          )
        )
      )
    )
  )
)

;; 应用备注修改：只替换第 5 元素，其余字段原样保留；空串=清空备注（合法）。
(defun SECT-APPLY-NOTE (/ old r txt)
  (setq old (nth *SECT-IDX* *SECT-WORK*))
  (if old
    (progn
      (setq txt (get_tile "note"))
      (if (null txt) (setq txt ""))
      (setq r (list (car old) (cadr old) (caddr old) (nth 3 old) txt))
      (setq *SECT-WORK* (SECT-REPLACE-NTH *SECT-IDX* r *SECT-WORK*))
      (SECT-FILLLIST)
      (SECT-FILLEDIT)
    )
  )
)

;; 备注框失焦回调：与当前行备注有差异才写入，避免无变化反复重建列表。
;; 备注允许清空，空串是有效值（与高程框不同）。
(defun SECT-ON-NOTE (why / old txt)
  (if (member why '(1 2))
    (progn
      (setq old (nth *SECT-IDX* *SECT-WORK*))
      (setq txt (get_tile "note"))
      (if (null txt) (setq txt ""))
      (if (and old (/= txt (if (nth 4 old) (nth 4 old) "")))
        (SECT-APPLY-NOTE)
      )
    )
  )
)

(defun SECT-ON-MOD ()
  (SECT-APPLY-ELEV)
)

(defun SECT-ON-DEL ()
  (if *SECT-WORK*
    (progn
      (setq *SECT-WORK* (SECT-DEL-NTH *SECT-IDX* *SECT-WORK*))
      (if (>= *SECT-IDX* (length *SECT-WORK*))
        (setq *SECT-IDX* (max 0 (1- (length *SECT-WORK*))))
      )
      (SECT-FILLLIST)
      (SECT-FILLEDIT)
      (SECT-HIGHLIGHT)
    )
  )
)

(defun SECT-ON-RESET ()
  (setq *SECT-WORK* (SECT-COPY-LST *SECT-AUTO*))
  (setq *SECT-IDX* 0)
  (SECT-FILLLIST)
  (SECT-FILLEDIT)
  (SECT-HIGHLIGHT)
)

;; “剖面换向”toggle 回调：勾选状态改变时执行一次数据反转。
;; 注意 toggle 的 $value 是“点击后的新状态”，而数据与 *SECT-REVERSED*
;; 在 new_dialog 时已按该状态对齐；这里只响应真正发生了变化的情况。
(defun SECT-ON-REVERSE (/ v)
  (setq v (get_tile "rev"))
  ;; 期望状态（"1"=T）与当前记录状态不一致时才翻转，避免 set_tile 回填误触发
  (if (/= (= v "1") (if *SECT-REVERSED* T nil))
    (progn
      (SECT-REVERSE-TOGGLE)
      (SECT-FILLLIST)
      (SECT-FILLEDIT)
      (SECT-HIGHLIGHT)
    )
  )
)

(defun SECT-ON-PICK (/ kv)
  (setq kv (atof (get_tile "kv")))
  (if (> kv 0.0) (setq *SECT-KV* kv))
  (done_dialog 2)
)

;; DCL 为模态对话框，滚轮缩放通常不可用，故提供按钮。
;; 以给定点为中心设置视图高度（ActiveX ZoomCenter 接受 WCS 点）
(defun SECT-ZOOM-CENTER (pt mag / vc)
  (if (< mag 1e-6) (setq mag 1e-6))
  (setq vc (vlax-3d-point (car pt) (cadr pt) 0.0))
  (vlax-invoke-method (vlax-get-acad-object) "ZoomCenter" vc mag)
  (princ)
)

;; AutoCAD 2017 之前 ssget "F" 不选取当前视图外的对象，剖线超出屏幕时
;; 那一段等高线就不会进选择集，导致部分交点缺失。栏选前先把视图临时
;; 缩放到整条剖线的包围盒（留 10% 余量），选完立刻恢复原视图。
(defun SECT-ZOOM-TO-FENCE (pts / xs ys xmin xmax ymin ymax pad p1 p2)
  (setq *SECT-VIEW-CTR*  (getvar "VIEWCTR"))   ; UCS 坐标
  (setq *SECT-VIEW-SIZE* (SECT-NUM (getvar "VIEWSIZE")))
  (setq *SECT-VIEW-SAVED* T)
  (setq xs (mapcar 'car pts) ys (mapcar 'cadr pts))
  (setq xmin (apply 'min xs) xmax (apply 'max xs))
  (setq ymin (apply 'min ys) ymax (apply 'max ys))
  ;; 水平或垂直剖线有一个方向尺寸为 0，补余量避免 ZOOM W 窗口退化
  (setq pad (max 1.0 (* 0.1 (max (- xmax xmin) (- ymax ymin)))))
  (setq p1 (list (- xmin pad) (- ymin pad))
        p2 (list (+ xmax pad) (+ ymax pad)))
  ;; ZOOM W 接受当前 UCS 坐标，而 pts 是 WCS
  (command "_.ZOOM" "_W" (trans p1 0 1) (trans p2 0 1))
  (princ)
)

;; 恢复栏选前的视图；VIEWCTR 是 UCS，ZoomCenter 需要 WCS
(defun SECT-RESTORE-VIEW ()
  (if *SECT-VIEW-SAVED*
    (progn
      (SECT-ZOOM-CENTER (trans *SECT-VIEW-CTR* 1 0) *SECT-VIEW-SIZE*)
      (setq *SECT-VIEW-SAVED* nil)
    )
  )
)

;; 缩放按钮：以当前高亮点为中心，f<1 放大，f>1 缩小。
(defun SECT-DO-ZOOM (f / rec pt)
  (setq rec (nth *SECT-IDX* *SECT-WORK*))
  (if rec
    (setq pt (SECT-POINT-AT-DIST *SECT-SEGS* (car rec)))
    (setq pt (SECT-POINT-AT-DIST *SECT-SEGS* 0.0))
  )
  (SECT-ZOOM-CENTER pt (* (SECT-NUM (getvar "VIEWSIZE")) f))
)

;; 高亮点接近或超出视口边缘时，保持当前缩放比例平移视图，使该点居中显示。
;; VIEWCTR 为 UCS 坐标，故把 WCS 点转换为 UCS 后比较。
(defun SECT-ENSURE-VISIBLE (pt / vs ss sx sy hw hh vc q dx dy zoomed)
  (setq vs (SECT-NUM (getvar "VIEWSIZE")))
  (setq ss (getvar "SCREENSIZE"))
  (setq sx (SECT-NUM (car ss)) sy (SECT-NUM (cadr ss)))
  (if (and (> vs 1e-9) (> sx 0.0) (> sy 0.0))
    (progn
      (setq hh (* 0.5 vs)
            hw (* 0.5 vs (/ sx sy))
            vc (getvar "VIEWCTR")
            q  (trans pt 0 1)
            dx (abs (- (car q) (car vc)))
            dy (abs (- (cadr q) (cadr vc)))
      )
      ;; 保留 20% 安全边距：点进入视口中间 80% 区域之外即居中
      (if (or (> dx (* 0.8 hw)) (> dy (* 0.8 hh)))
        (progn
          (SECT-ZOOM-CENTER pt vs)
          (setq zoomed T)
        )
      )
    )
  )
  zoomed  ; 返回是否已平移视图，供旧版刷新补丁避免重复重绘
)

(defun SECT-SHOW-DIALOG (/ st)
  (setq *SECT-DCLID* (load_dialog *SECT-DCL*))
  (if (or (null *SECT-DCLID*) (< *SECT-DCLID* 0))
    (progn (princ "\n错误：DCL 加载失败。") 0)
    (progn
      (if (not (new_dialog "SECT" *SECT-DCLID*))
        (progn
          (unload_dialog *SECT-DCLID*)
          (setq *SECT-DCLID* nil)
          0
        )
        (progn
          (set_tile "kv" (SECT-FMTNUM *SECT-KV*))
          (set_tile "rev" (if *SECT-REVERSED* "1" "0"))
          (SECT-FILLLIST)
          (SECT-FILLEDIT)
          (SECT-HIGHLIGHT)
          (action_tile "pts"   "(SECT-ON-SEL $value)")
          (action_tile "rev"   "(SECT-ON-REVERSE)")
          (action_tile "elev"  "(SECT-ON-ELEV $reason)")
          (action_tile "note"  "(SECT-ON-NOTE $reason)")
          (action_tile "kv"    "(SECT-ON-KV)")
          (action_tile "mod"   "(SECT-ON-MOD)")
          (action_tile "del"   "(SECT-ON-DEL)")
          (action_tile "reset" "(SECT-ON-RESET)")
          (action_tile "pick"  "(SECT-ON-PICK)")
          (action_tile "zoomin"  "(SECT-DO-ZOOM 0.5)")
          (action_tile "zoomout" "(SECT-DO-ZOOM 2.0)")
          (action_tile "accept" "(done_dialog 1)")
          (action_tile "cancel" "(done_dialog 0)")
          (setq st (start_dialog))
          (unload_dialog *SECT-DCLID*)
          (setq *SECT-DCLID* nil)
          st
        )
      )
    )
  )
)

;; 图上新增：对话框退出后在平面剖线上点取，投影得到里程，高程按已有数据插值。
;; 新点按里程升序插入数据表，避免追加到末尾导致剖面线出现“往回走”的折返。
(defun SECT-PICK-MANUAL (/ p d z r i found)
  (setq p (getpoint "\n在原图剖线上点取要新增的位置: "))
  (if p
    (progn
      (setq p (trans p 1 0))
      (setq d (SECT-DIST-AT-POINT *SECT-SEGS* p))
      (setq z (SECT-ELEV-AT-DIST *SECT-WORK* d))
      (setq r (list d z "手工" (SECT-POINT-AT-DIST *SECT-SEGS* d) ""))
      (setq *SECT-WORK* (SECT-INSERT-SORTED r *SECT-WORK*))
      ;; 定位新插入的行，使返回界面后高亮的是刚新增的点
      (setq i 0 found nil)
      (foreach x *SECT-WORK*
        (if (and (not found) (= (car x) d) (= (cadr x) z))
          (progn
            (setq *SECT-IDX* i)
            (setq found T)
          )
        )
        (setq i (1+ i))
      )
    )
  )
)

(defun SECT-DIALOG-LOOP (/ st)
  (setq st (SECT-SHOW-DIALOG))
  (while (= st 2)
    (SECT-PICK-MANUAL)
    (setq st (SECT-SHOW-DIALOG))
  )
  (= st 1)
)

;; ---------------------------- 清理与错误 -----------------------------------
(defun SECT-CLEANUP ()
  ;; 异常中断时兜底恢复临时缩放前的视图（正常流程已清除标志）
  (SECT-RESTORE-VIEW)
  (if (and *SECT-DCLID* (> *SECT-DCLID* 0))
    (progn (unload_dialog *SECT-DCLID*) (setq *SECT-DCLID* nil))
  )
  ;; 临时 DCL 用完后删除（此时对话框已卸载）
  (SECT-DCL-REMOVE)
  (if (and *SECT-MARK*  (entget *SECT-MARK*))
    (progn (entdel *SECT-MARK*)  (setq *SECT-MARK* nil))
  )
  (if (and *SECT-XLINE1* (entget *SECT-XLINE1*))
    (progn (entdel *SECT-XLINE1*) (setq *SECT-XLINE1* nil))
  )
  (if (and *SECT-XLINE2* (entget *SECT-XLINE2*))
    (progn (entdel *SECT-XLINE2*) (setq *SECT-XLINE2* nil))
  )
  (if (and *SECT-MARK2* (entget *SECT-MARK2*))
    (progn (entdel *SECT-MARK2*) (setq *SECT-MARK2* nil))
  )
  (if *SECT-OLDECHO* (setvar "CMDECHO" *SECT-OLDECHO*))
  (if *SECT-OLDOS*   (setvar "OSMODE"  *SECT-OLDOS*))
  (if *SECT-OLDERR*  (setq *error* *SECT-OLDERR*))
)

;; 错误处理器与命令环境初始化抽成公共函数，供 SECT / SECTE 共用
(defun SECT-ERROR (msg)
  (SECT-CLEANUP)
  (if (and msg (not (wcmatch (strcase msg) "*CANCEL*,*QUIT*,*BREAK*")))
    (princ (strcat "\nSECT 错误: " msg))
  )
  (princ)
)

(defun SECT-SETUP ()
  (setq *SECT-OLDERR*  *error*)
  (setq *SECT-OLDECHO* (getvar "CMDECHO"))
  (setq *SECT-OLDOS*   (getvar "OSMODE"))
  (setvar "CMDECHO" 0)
  (setvar "OSMODE" 0)
  (setq *error* SECT-ERROR)
)

;; ---------------------------- 命令入口 -------------------------------------
(defun C:SECT (/ ent typ pts segs ss en elist i bp zs nz)
  (SECT-SETUP)
  (setq *SECT-OBJS* nil)
  ;; 新剖面重新采样为正向，清除上一张图的换向状态
  (setq *SECT-REVERSED* nil)
  ;; 内嵌 DCL 写出到临时目录，不再依赖外部 SECT.DCL 或支持路径
  (setq *SECT-DCL* (SECT-DCL-PREPARE))
  (setq *SECT-DCL-TMP* *SECT-DCL*)

  (if (not *SECT-DCL*)
    (princ "\n错误：临时 DCL 生成失败，未绘制剖面。")
    (progn
      (setq ent (car (entsel "\n选择剖线（直线/多段线）: ")))
      (if (null ent)
        (princ "\n未选择剖线。")
        (progn
          (setq typ (cdr (assoc 0 (entget ent))))
          (if (not (member typ '("LINE" "LWPOLYLINE" "POLYLINE")))
            (princ "\n剖线必须是直线或多段线。")
            (progn
              (setq pts (SECT-GETPOLY ent))
              (if (< (length pts) 2)
                (princ "\n剖线顶点不足。")
                (progn
                  (setq segs  (SECT-PTSEGS pts (SECT-CLOSED-P ent)))
                  (setq *SECT-TOTAL*
                        (apply '+ (mapcar '(lambda (s) (nth 3 s)) segs)))
                  ;; 栏选候选等高线：先临时缩放到整条剖线范围，
                  ;; 否则 AutoCAD 2012 会漏掉视图外那一端的等高线；选完立即恢复视图
                  (SECT-ZOOM-TO-FENCE pts)
                  (setq ss (ssget "F"
                                  (mapcar '(lambda (p) (trans p 0 1)) pts)
                                  '((0 . "LWPOLYLINE,POLYLINE"))))
                  (SECT-RESTORE-VIEW)
                  (setq elist nil i 0)
                  ;; ssget 无命中时返回 nil，直接传给 ssname 会报 lselsetp nil；
                  ;; 此时按“无交点”处理，仍可在界面中手工加点。
                  (if ss
                    (while (setq en (ssname ss i))
                      (if (/= en ent) (setq elist (cons en elist)))
                      (setq i (1+ i))
                    )
                  )
                  (setq *SECT-AUTO* (SECT-COLLECT elist segs))
                  ;; 剖线两端点也作为交点，高程取最近的交点高程
                  (setq *SECT-AUTO*
                        (SECT-ADD-ENDPOINTS *SECT-AUTO* segs *SECT-TOTAL*))
                  (setq nz 0)
                  (foreach r *SECT-AUTO*
                    (if (not (equal (cadr r) 0.0 1e-9)) (setq nz (1+ nz)))
                  )
                  (princ (strcat "\n读取到 " (itoa (length *SECT-AUTO*))
                                 " 个采样点（含剖线两端），其中高程非零点 "
                                 (itoa nz) " 个。"))
                  (if (null *SECT-AUTO*)
                    (princ "\n提示：未找到交点，可在界面中手工加点。")
                  )
                  ;; 先读数据、先改数据；插入基点留到数据确认之后再指定
                  (setq *SECT-SEGS* segs)
                  (setq *SECT-KV* 1.0)
                  (setq *SECT-WORK* (SECT-COPY-LST *SECT-AUTO*))
                  (setq *SECT-IDX* 0)
                  (SECT-INIT-MARK)
                  (if (SECT-DIALOG-LOOP)
                    (progn
                      ;; 确认时剔除高程为 0 的点，不参与绘图；先算轴范围才能由图左下角反推基点
                      (setq *SECT-PTS* (SECT-DEL-ZERO (SECT-COPY-LST *SECT-WORK*)))
                      (SECT-UPDATE-ZRANGE *SECT-PTS*)
                      (setq bp (getpoint "\n数据已确认，指定整张剖面图的左下角: "))
                      (if bp
                        (progn
                          (setq bp (trans bp 1 0))
                          (setq bp (SECT-BASE-FROM-CORNER bp))
                          (setq *SECT-X0* (car bp) *SECT-Y0* (cadr bp))
                          (SECT-DRAW)
                          (princ "\n剖面绘制完成。需要再改数据重画时输入 SECTE。")
                        )
                        (princ "\n未指定左下角，未绘制剖面。")
                      )
                    )
                    (princ "\n已取消。")
                  )
                )
              )
            )
          )
        )
      )
    )
  )
  (SECT-CLEANUP)
  (princ)
)

;; 重新编辑已生成剖面的采样数据，确认后重新指定左下角另画一幅（旧图保留）
(defun C:SECTE (/ bp)
  (if (or (null *SECT-PTS*) (null *SECT-SEGS*))
    (princ "\n尚未生成剖面，请先运行 SECT。")
    (progn
      (SECT-SETUP)
      ;; 内嵌 DCL 写出到临时目录，不再依赖外部 SECT.DCL 或支持路径
      (setq *SECT-DCL* (SECT-DCL-PREPARE))
      (setq *SECT-DCL-TMP* *SECT-DCL*)
      (if (not *SECT-DCL*)
        (princ "\n错误：临时 DCL 生成失败，未重新绘制剖面。")
        (progn
          ;; 以上次确认的数据为起点，剖线保持不变；插入基点每次重新指定
          (setq *SECT-WORK* (SECT-COPY-LST *SECT-PTS*))
          (setq *SECT-IDX* 0)
          (SECT-INIT-MARK)
          (if (SECT-DIALOG-LOOP)
            (progn
              ;; 确认时剔除高程为 0 的点，不参与绘图；先算轴范围才能由图左下角反推基点
              (setq *SECT-PTS* (SECT-DEL-ZERO (SECT-COPY-LST *SECT-WORK*)))
              (SECT-UPDATE-ZRANGE *SECT-PTS*)
              (setq bp (getpoint "\n数据已确认，指定整张剖面图的左下角: "))
              (if bp
                (progn
                  (setq bp (trans bp 1 0))
                  (setq bp (SECT-BASE-FROM-CORNER bp))
                  (setq *SECT-X0* (car bp) *SECT-Y0* (cadr bp))
                  (SECT-DRAW)
                  (princ "\n剖面已按修改后的数据在指定位置重新生成。")
                )
                (princ "\n未指定左下角，未绘制剖面。")
              )
            )
            (princ "\n已取消，原剖面保持不变。")
          )
        )
      )
      (SECT-CLEANUP)
    )
  )
  (princ)
)

(princ "\n命令已加载：SECT 切剖面；SECTE 重新编辑已生成的剖面。")
(princ)
